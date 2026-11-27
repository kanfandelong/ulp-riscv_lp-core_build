# ULP RISC-V / LP Core 固件构建（CMake + Ninja）

本工程构建 ULP 协处理器固件。构建系统已从 SCons 迁移到 **CMake + Ninja**，
并且不再维护任何手写的 include / 源文件列表：所有 SDK 相关数据都从
`sdk/<版本>/` 这棵**精简组件树**的 CMake 配置里自动提取。

---

## 1. 快速开始

```powershell
setup.bat                            # 检查依赖（cmake / ninja / riscv 工具链 / python）
setup.bat -Install                   # 缺失的自动下载到 .tools\（无需管理员权限）

.\build.ps1                          # 默认：esp32s3 + SDK V6（→ sdk/v6.1.1）
.\build.ps1 -SdkVersion V5           # 大版本：自动选 sdk/ 下最新的 v5.x 树
.\build.ps1 -SdkVersion v5.5.6       # 也可以写精确目录名
.\build.ps1 -Chip esp32p4 -HwVersion 3
.\build.ps1 -Clean                   # 删除 build/ 后重新配置
.\build.ps1 -Target clean            # 只清理构建产物
.\build.ps1 -VerboseOutput           # 打印完整编译/链接命令行
```

`build.bat` / `setup.bat` 是同名参数的 cmd 封装（内部调用对应的 `.ps1`）。

> 若 PowerShell 执行策略禁止直接运行未签名脚本（提示 `is not digitally signed`），
> 请使用 `build.bat` / `setup.bat`，或显式带策略运行：
> `powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1`

### 依赖与自动安装

| 依赖 | 版本 | 说明 |
| --- | --- | --- |
| Python 3 | ≥ 3.6 | `esp32ulp_mapgen.py` 与 `tools/*.py` 需要 |
| CMake | ≥ 3.22 | 构建入口 |
| Ninja | 任意 | CMake 生成器 |
| riscv32-esp-elf | `esp-15.2.0_20251204` | 交叉工具链（v6.1.1 与 v5.5.6 通用） |

`setup.bat` 只做检查并给出报告；`setup.bat -Install` 会把缺失的 cmake / ninja /
工具链下载到仓库内的 `.tools/`（已被 `.gitignore` 忽略），不修改系统 PATH、不需要管理员
权限，`build.ps1` 会自动把 `.tools\cmake\bin`、`.tools\ninja` 加进本次进程的 PATH，
`cmake/toolchain.cmake` 会优先在 `.tools/` 里找工具链。

```powershell
setup.bat -Install                 # 全部安装
setup.bat -Install -SkipToolchain  # 只装 cmake / ninja（工具链已有）
setup.bat -ToolchainRoot D:\tools\riscv32-esp-elf   # 已有工具链，只让它找到
```

**可移植性**：脚本里没有任何本机专用路径，探测点全部是可选的，按下列顺序取第一个存在的：

1. `-ToolchainBin <含 riscv32-esp-elf-gcc.exe 的目录>` / `-ToolchainRoot <含 <版本> 子目录的目录>`
2. `<仓库>/.tools/riscv32-esp-elf`（`setup.bat -Install` 的安装位置）
3. `<仓库>/riscv32-esp-elf`（可选的工程内链接）
4. `PATH` 中的 `riscv32-esp-elf-gcc`
5. `$env:IDF_TOOLS_PATH/tools/riscv32-esp-elf`
6. `~/.espressif/tools/riscv32-esp-elf`（ESP-IDF 默认位置）

Python 需要自行安装（脚本只报告，不自动装）。工具链约 900 MB，下载前会打印体积；
CI 中可用 `setup.bat -Install -Confirm:$false` 非交互执行。国内网络可加
`-GithubAssets https://dl.espressif.cn/github_assets` 走镜像。

也可以直接使用原生的 CMake 命令：

```powershell
cmake -S . -B build -G Ninja -DULP_CHIP=esp32s3 -DULP_SDK_VERSION=V6
cmake --build build
```

### 示例应用（`src/ulp_riscv_example.c`）

仓库里只带一个最小示例：ULP-RISC-V 每次启动把 `wakeup_count` 加一、采样一次
`BUTTON_GPIO`，每 5 次唤醒通知主 CPU。两个全局变量位于 RTC 内存，会跨唤醒保持，
并通过 `esp32ulp_mapgen.py` 导出给主程序：

```c
extern uint32_t ulp_wakeup_count;   /* build/ulp-riscv.h */
extern uint32_t ulp_button_level;
```

把自己的应用放进 `src/`（或任意目录）即可：

```powershell
build.bat                              # 构建 src/ 里的示例
build.bat -AppSourceDir D:\my-ulp-app  # 构建自己的应用
```

> 示例只针对 ULP-RISC-V（esp32s2/esp32s3）；构建 `lp_core` 芯片时源码里的 `#error`
> 会提示改用 `ulp_lp_core_*` API。

构建产物（`build/`）：

| 文件 | 说明 |
| --- | --- |
| `ulp-riscv.elf` | 可执行文件（调试用） |
| `ulp-riscv.bin` | 烧写到 ULP 内存的镜像 |
| `ulp-riscv.map` | 链接 map |
| `ulp-riscv.sym` | 符号表（`readelf -sW`） |
| `ulp-riscv.h` / `ulp-riscv.ld` | 供主程序引用 ULP 变量的导出文件 |
| `sdkconfig.h` / `sdkconfig.cmake` | 生成的配置头 / 配置变量 |
| `compile_commands.json` | 同时复制一份到工程根目录，供 IntelliSense 使用 |

构建结束会打印 RAM 占用：

```
RAM:   [                    ]  3.6% (used 148 bytes from 4096 bytes)
```

---

## 2. 构建数据来自哪里

| 数据 | 来源 | 处理脚本 |
| --- | --- | --- |
| 组件 include 目录、组件依赖图 | `sdk/<版本>/*/CMakeLists.txt` 中的 `idf_component_register()` / `target_include_directories()` | `cmake/scan_components.cmake` |
| ULP 核心源码、链接脚本模板、链接选项、`bin/sym/mapgen` 规则 | `sdk/<版本>/ulp/cmake/IDFULPProject.cmake` | `cmake/sdk_ulp_project.cmake` |
| `CONFIG_*` 宏 | `sdkconfig.defaults` + 芯片覆盖（`cmake/gen_sdkconfig.cmake`） | `cmake/gen_sdkconfig.cmake` |
| 应用源码 | `src/` 下所有 `.c/.S/.s`（`file(GLOB_RECURSE ... CONFIGURE_DEPENDS`）；也可用 `-DULP_APP_SOURCE_DIR` 指定别的目录 | `CMakeLists.txt` |
| 交叉工具链 | 自动探测（见第 6 节） | `cmake/toolchain.cmake` |

### 组件扫描做了什么

`cmake/scan_components.cmake` 以**脚本模式**运行，逐个执行组件的 `CMakeLists.txt`
并记录它们发布的数据：

* 以 `ulp` 组件为入口，按 `REQUIRES` / `PRIV_REQUIRES` 决定 include 顺序
  （组件内的声明顺序保持不变，`hal` 等组件依赖 `include_next`，顺序有意义）。
* 精简树中**其余所有组件也会被纳入**。精简 SDK 本身就是组件集合，这样即使
  某些包装组件被裁掉（例如 `esp_driver_gpio`、`esp_hal_gpspi`），
  `esp_hal_gpio` 等实际组件的头文件依然可用。
* `add_subdirectory()` 指向的子目录会被递归展开，例如
  `esp_hw_support/port/<chip>/CMakeLists.txt`、`esp_system/port/`，它们通过
  `target_include_directories()` 追加的头文件目录同样会被采集。
* 声明了但目录不存在的 include 会被丢弃（精简树特性），configure 时会给出统计。
* 扫描过程中 `target_*`、`add_subdirectory`、`set_property`、`add_custom_command`
  等会创建/修改真实目标的命令都被替换为空实现，只取数据、不影响实际构建。

---

## 3. 参数（与旧 SCons 对照）

| 新参数（`build.ps1` / CMake） | 旧 SCons 参数 | 默认值 |
| --- | --- | --- |
| `-Chip` / `-DULP_CHIP` | `CHIP=` | `esp32s3` |
| `-SdkVersion` / `-DULP_SDK_VERSION` | `SDK_VERSION=` | `V6`（大版本；也接受 `V5`、精确目录名 `v6.1.1`） |
| `-AppName` / `-DULP_APP_NAME` | `APPNAME=` | `ulp-riscv` |
| `-HwVersion` / `-DULP_HW_VERSION` | `HW_VERSION=` | 空（`esp32p4` 时按 3 处理） |
| `-Sdkconfig` / `-DULP_SDKCONFIG_FILE` | —（旧版靠 `sdkconfig/<版本>.py`） | 空（用工程根目录的 `sdkconfig`） |
| `-AppSourceDir` / `-DULP_APP_SOURCE_DIR` | — | `src`（仓库自带的最小示例） |
| `-VerboseOutput` / `-DCMAKE_VERBOSE_MAKEFILE=ON` | `VERBOSE=1` | 关闭 |
| `-Clean` | 手工删除 `build/` | — |
| `-Target clean` | `scons -c` | — |

其他可选参数：

* `-UlpType` / `-DULP_ULP_TYPE`：`riscv` 或 `lp_core`，留空时按芯片推导
  （`esp32s2/esp32s3` → `riscv`，其余 → `lp_core`）。
* `-ToolchainBin` / `-DULP_TOOLCHAIN_BIN`：直接指定包含 `riscv32-esp-elf-gcc` 的目录。
* `-Sdkconfig` / `-DULP_SDKCONFIG_FILE`：继承主工程的 `sdkconfig`（详见第 4 节）。
* `-DULP_APP_SOURCE_DIR`：应用源码目录，默认 `<project>/src`；批量测试官方示例时指向
  示例的 `main/ulp` 即可（见第 8 节）。
* `-DULP_VAR_PREFIX`：`esp32ulp_mapgen.py` 的符号前缀，默认 `ulp_`。
* `-DULP_EXTRA_COMPILE_FLAGS` / `-DULP_EXTRA_LINK_FLAGS`：追加编译/链接参数。
* `-DULP_COPY_COMPILE_COMMANDS=OFF`：不把 `compile_commands.json` 复制到工程根目录。

> 注意：PowerShell 调用原生 `cmake` 时，含点号的 `-D` 值必须整体加引号，
> 例如 `cmake ... "-DULP_SDK_VERSION=v5.5.6"`；`build.ps1` 内部已处理好。

---

## 4. 配置（CONFIG_ 宏）

`cmake/gen_sdkconfig.cmake` 在 configure 阶段生成 `build/sdkconfig.h` 与
`build/sdkconfig.cmake`，合并顺序（后者覆盖前者）：

1. 脚本内置基线（ULP 必需项：`CONFIG_ULP_COPROC_RESERVE_MEM`、`CONFIG_ULP_SHARED_MEM`、
   `CONFIG_SOC_LP_*`、log 默认值等）
2. `sdkconfig.defaults`
3. `sdkconfig.defaults.<CHIP>`（如 `sdkconfig.defaults.ESP32S3`）
4. **`-Sdkconfig <文件>`（`-DULP_SDKCONFIG_FILE`）**；未指定时使用工程目录下的
   `sdkconfig` 或 `sdkconfig.h.defaults`（二者只能存在一个，否则 configure 报错）
5. 由芯片推导的覆盖项：`CONFIG_IDF_TARGET*`、`CONFIG_ULP_COPROC_TYPE_RISCV/LP_CORE`，
   以及仅在配置文件未定义时兜底的 `CONFIG_ESP32P4_SELECTS_REV_LESS_V3`、
   `CONFIG_ESP_REV_MIN_FULL`、`CONFIG_ESP_ROM_HAS_LP_ROM`
6. **SoC 能力宏**：直接由 `sdk/<版本>/soc/<chip>/include/soc/soc_caps.h` 生成
   `CONFIG_SOC_*`（IDF 是靠 Kconfig 做的，本工程不跑 Kconfig）。这一步是必需的：
   `esp_system/ld/ld.common` 用 `#if CONFIG_SOC_RTC_MEM_SUPPORTED` 决定是否定义
   `RESERVE_RTC_MEM`，而 LP core 的链接脚本依赖它，缺了会链接失败。
7. **链接脚本里出现的 `CONFIG_*`**：`ld.common` 与 ULP 链接脚本模板中被引用但未配置的
   选项统一补 `0`（等价于 Kconfig 中未选中的状态）。

### 推荐：直接继承主工程的 sdkconfig

ULP 镜像的 `CONFIG_ULP_COPROC_RESERVE_MEM`、`CONFIG_ULP_SHARED_MEM` 必须和加载它的
主工程（HP 侧）**完全一致**，否则 RTC 内存预留、共享内存偏移和 RAM 统计都会对不上。
因此最省事也最安全的做法是让 ULP 构建直接用主工程的那份配置：

```powershell
build.bat -Sdkconfig D:\path\to\main_project\sdkconfig
```

* 不需要复制文件：`CMakeLists.txt` 会把该路径加入 `CMAKE_CONFIGURE_DEPENDS`，
  主工程改了 `sdkconfig` 后，下一次 ULP 构建会自动重新配置。
* 想"手工复制"也完全等价：把主工程的 `sdkconfig` 拷到本工程根目录即可（未指定
  `-Sdkconfig` 时会自动使用它）。
* 生效的值会覆盖 `sdkconfig.defaults`，所以 `CONFIG_SOC_*` 能力宏、`CONFIG_ULP_*`
  特性开关、日志级别等都会跟着主工程走，不再依赖本工程手写的子集。
* 两份文件的目标芯片 / ULP 类型会做一致性校验：若 `sdkconfig` 是 `ESP32P4` 而
  `-Chip esp32s3`，或它选的是 `LP_CORE` 而当前构建 `riscv`，configure 会直接报错，
  避免静默产出错误镜像。

`y/n` 在 `sdkconfig.h` 中写为 `1` / 省略（与 ESP-IDF kconfig 一致），
在 `sdkconfig.cmake` 中保留 `y` / 空。**不要手工修改 `build/sdkconfig.h`**，
改 `sdkconfig.defaults`（或主工程 sdkconfig）后重新构建即可。

---

## 5. 目录结构

```
CMakeLists.txt                     构建入口
build.ps1 / build.bat              构建命令封装
setup.bat                          依赖检查 / 自动安装入口
cmake/
  toolchain.cmake                  交叉工具链探测与设置
  gen_sdkconfig.cmake              CONFIG_* -> sdkconfig.h / sdkconfig.cmake
  scan_components.cmake            组件数据采集（脚本模式）
  sdk_ulp_project.cmake            载入 SDK 自带的 IDFULPProject.cmake
  ram_usage.cmake                  RAM 占用报告
tools/
  setup_deps.ps1                   依赖检查与下载（setup.bat 的实际实现）
  sync_sdk.py                      从 ESP-IDF 源码重新生成 sdk/<版本>/
  test_examples.py                 用官方 ULP 示例批量测试构建系统
src/ulp_riscv_example.c            最小示例应用（仓库自带）
include/                           工程级头文件目录（放 .gitkeep 以便随仓库分发）
sdk/<版本>/                        精简组件树（每个子目录一个 ESP-IDF 组件）
legacy/scons/                      迁移前的 SCons 构建脚本与 .py 配置（仅存档）
local-app/                         本机私有应用目录（gitignore，用 -AppSourceDir 构建）
LICENSE / NOTICE                   Apache-2.0 许可证与第三方声明
.tools/                            本机安装的 cmake / ninja / 工具链（gitignore）
```

仓库内容约定：`sdk/`（约 200 MB，纯文本）**随仓库提交**，以便 clone 后即可构建；
`build/`、`build_tests/`、`.tools/`、`riscv32-esp-elf/`、`local-app/`、
`compile_commands.json`、`sdkconfig` 等生成物/本机文件由 [.gitignore](.gitignore) 排除。

---

## 6. 工具链探测顺序

`cmake/toolchain.cmake` 依次尝试（找到即用，全部是可选项）：

1. `-DULP_TOOLCHAIN_BIN=<含 riscv32-esp-elf-gcc 的目录>`
2. `<仓库>/.tools/riscv32-esp-elf/<版本>/riscv32-esp-elf/bin`（`setup.bat -Install` 的位置）
3. `<仓库>/riscv32-esp-elf/<版本>/riscv32-esp-elf/bin`（可选的项目内链接）
4. `PATH` 中的 `riscv32-esp-elf-gcc`
5. `$env:IDF_TOOLS_PATH/tools/riscv32-esp-elf/...`
6. `~/.espressif/tools/riscv32-esp-elf/...`（ESP-IDF 默认位置）
7. 上述根目录下任意已安装版本（取最新）

`esp-15.2.0_20251204` 对这一代工具链（crosstool-NG 15.2.0）同时适用于 `v6.1.1`
和 `v5.5.6` 两棵 SDK 树，因此不按 SDK 版本映射工具链；需要别的 GCC 时用
`-DULP_TOOLCHAIN_BIN` 指定即可。

注意：若 `<仓库>/riscv32-esp-elf` 是一份不完整的拷贝，交叉编译器会因为找不到 `as`
而失败（`cannot execute 'as'`），删掉它或改用 `.tools/` 安装即可。

---

## 7. 更新 sdk/ 中的组件树

`sdk/<版本>/` 是**从 ESP-IDF 源码裁剪出来的最小组件集**，用脚本重新生成，不要手工改：

```powershell
# 从本机 ESP-IDF 源码重新同步（会自动删除并重建 sdk/<版本>/）
python tools/sync_sdk.py --idf <IDF源码目录>\esp-idf-v6.1.1
python tools/sync_sdk.py --idf <IDF源码目录>\esp-idf-v5.5.6

# 只看会复制哪些内容，不落盘
python tools/sync_sdk.py --idf <IDF源码目录>\esp-idf-v6.1.1 --dry-run
```

脚本会：

* 只复制 ULP 构建真正需要的组件（列表见脚本里的 `COMPONENTS`，按大版本区分：
  IDF 5.x 的 `driver` 尚未完全拆分、IDF 6.x 则是 `esp_hal_*` / `esp_driver_*` 细分组件）；
* 丢弃组件内的 `test_apps`、`test`、`docs` 等目录以及 `*.md/*.rst/图片`；
* 在 `sdk/<版本>/SDK-MANIFEST.json` 里记录来源路径、版本、组件清单与文件数。

当前支持矩阵（构建时用大版本即可，如 `V6` / `V5`，会自动落到下表最新的那棵树）：

| SDK 树 | 构建参数 | 来源 | 组件数 | 体积 | 状态 |
| --- | --- | --- | --- | --- | --- |
| `sdk/v6.1.1` | `V6`（默认） | esp-idf-v6.1.1（最新 6.x） | 23 | ≈108 MB | ULP-RISC-V 构建通过 |
| `sdk/v5.5.6` | `V5` | esp-idf-v5.5.6（最新 5.x） | 12 | ≈93 MB | ULP-RISC-V 构建通过 |
| （v4.4.8） | — | esp-idf-v4.4.8 | — | — | 未纳入，见下 |

**为什么没有 v4.4.8**：4.4 的 ULP-RISC-V 是本工程无法复用的早期实现——没有
`components/ulp/cmake/IDFULPProject.cmake`（ULP 子工程由另一套 `cmake/CMakeLists.txt`
独立工程驱动），ULP 核心只有 `start.S`/`ulp_riscv_utils.c`/`ulp_riscv_adc.c`，使用
`ulp_riscv_shutdown()` 而不是 `ulp_riscv_halt()`，也没有 `ulp_riscv_gpio_wakeup_clear()`
和 UART/print/I2C 辅助函数，链接脚本模板名与配置宏（`CONFIG_ESP32S3_ULP_COPROC_RESERVE_MEM`、
`*.ulp.riscv.ld`、`*.periperals.ld`）也都是旧命名。要支持它需要单独一套兼容构建路径，
且当前 `src/` 应用在 4.4 上无法编译，因此不纳入。

---

## 8. 批量测试官方 ULP 示例

`tools/test_examples.py` 把 ESP-IDF 各版本源码里 `examples/system/ulp/` 的官方示例
（`main/ulp` 或 `main/lp_core` 下的 ULP 应用源码）直接交给本构建系统编译、链接，
并校验产物：

```powershell
python tools/test_examples.py --idf-root <包含 esp-idf-v* 的目录>
python tools/test_examples.py --idf-root ... --versions v6.1.1 --families ulp_riscv
python tools/test_examples.py --idf-root ... --chips esp32s3 --filter gpio --keep --jobs 8
```

`--idf-root` 指向"包含 `esp-idf-v*` 源码目录的那一层"；也可以用环境变量
`IDF_GITHUB_CODE` 指定，脚本不内置任何本机路径。

行为：

* 每个用例用独立的 build 目录（`build_tests/<版本>-<family>-<示例>-<芯片>`），
  通过 `-DULP_APP_SOURCE_DIR=<示例>/main/ulp` 让构建系统编译示例代码；
* 自动把示例的 `sdkconfig.defaults` 与 `main/Kconfig.projbuild` 里的字面量默认值合成
  一份 sdkconfig 传入（本工程不跑 Kconfig，但 `CONFIG_EXAMPLE_*` 会被示例源码直接使用）；
* 按 SoC 能力/示例 README 跳过不支持的组合（`lp_adc`/`lp_spi`/`lp_touch` 需要只有
  ESP32-P4 才有的 LP 外设，C6 记为 SKIP）；
* 若链接因 ULP RAM 不足（`not within region`）失败，会用 8192 字节重试一次，并标注
  "needs 8192 bytes ULP RAM"，与真正的构建失败区分；
* 校验产物：`ulp-riscv.bin` 存在、`ulp-riscv.ld` 中 `ulp_reset_vector` 落在 RTC DRAM
  （ULP-RISC-V 必须正好 `0x50000000`）。

当前结果（v6.1.1 与 v5.5.6 一致）：

| family | 覆盖示例 | 结果 |
| --- | --- | --- |
| `ulp_riscv`（esp32s3） | adc、ds18b20_onewire、gpio、gpio_interrupt、gpio_pulse_counter（6.x）、i2c、interrupts、touch、uart_print | 全部 PASS |
| `lp_core`（esp32p4 / esp32c6） | gpio、gpio_intr_pulse_counter、gpio_wakeup、inter_cpu_critical_section、interrupt、lp_adc、lp_i2c、lp_mailbox（6.x）、lp_spi、lp_timer_interrupt、lp_touch | 53 PASS / 6 SKIP（C6 无 LP ADC/SPI/Touch） |

> `lp_adc` 示例自带的 reserve 只有 4096 字节，连 libgcc 的 64 位除法都放不下，链接会
> 溢出；实际工程把 `CONFIG_ULP_COPROC_RESERVE_MEM` 调大即可（测试用 8192 通过）。

这批测试暴露并已修复的问题：`CONFIG_SOC_*` 能力宏缺失（LP core 链接脚本的
`RESERVE_RTC_MEM` 因此取不到值）、链接脚本引用的 `CONFIG_*` 未定义、
`CONFIG_ESP_CONSOLE_UART_NUM` 缺失（`lp_core_print.c` 在代码里直接使用）、
5.x 组件集缺 `esp_driver_i2s`（`driver/lp_i2s_vad.h`）。

---

## 9. 与迁移前（SCons）的对照

* **产物一致**：`esp32s3` 下，`ulp-riscv.bin` 与迁移前 SCons 构建的结果**逐字节相同**
  （SHA256 `4fb31bbf…4955d`）；用 `v6.1.1`、`v5.5.6` 两棵新树构建出的镜像也与此一致。
* **链接脚本**：改用 SDK 自带的 `sdk/<版本>/ulp/ld/*.ld`，其对象名匹配 CMake 的
  命名规则（`ulp_riscv_vectors.S.obj`）；工程内原先的 `sdk/ld/*.ld` 已归档到
  `legacy/scons/ld/`。
* **`sdkconfig.h` 位置**：由工程根目录改为 `build/`（编译命令里已包含该目录）。
* **配置来源**：`sdkconfig/<版本>.py`（手写的 include/源码列表）已废弃，
  归档到 `legacy/scons/sdkconfig/`，仅供查阅。
* **编译数据库**：`compile_commands.json` 由 CMake 生成于 `build/`，每次链接后
  复制到工程根目录；`.vscode/c_cpp_properties.json` 已改为读取 `build/compile_commands.json`。

---

## 10. 常见问题

**切换 SDK 版本 / 工具链**
换 SDK 版本（如 `-SdkVersion V5`）不需要清缓存，下一次 configure 会重新解析
`V5 → sdk/v5.5.6` 并按新树重建；只有换工具链（`-ToolchainBin`）时 `build.ps1`
才会自动清除 CMake 缓存。直接使用 `cmake` 换工具链时，请自行删除
`build/CMakeCache.txt` 或整个 `build/`。

**`esp32p4` / `lp_core` 编译报 `#error "This example targets ULP-RISC-V..."`**
`src/ulp_riscv_example.c` 是 ULP-RISC-V 示例。`lp_core` 目标需要包含
`ulp_lp_core.h` 的应用源码（可用 `-AppSourceDir` 指向，参考
`sdk/<版本>/ulp/lp_core` 与 SDK 的 `examples/system/ulp/lp_core`）；
SDK 侧的源码、include、链接脚本已由组件配置正确生成。

**新增/删除 `src/` 下的源文件**
构建时自动重新配置并纳入（`CONFIGURE_DEPENDS`），无需手工改脚本。

**只改了一个文件，为什么会重编很多**
只有依赖它的目标会重编；`sdkconfig.h`、组件 CMakeLists、`sdkconfig.defaults`
的变化会触发重新配置，这是预期行为。

**想恢复旧的 SCons 构建**
`legacy/scons/` 中有 `ulp_build.py`、`.py` 配置和链接脚本；同时需要恢复工程根目录
下可用的 `riscv32-esp-elf` 工具链链接。

**`setup.bat` 说工具链缺失，但我明明装了**
它在 `-ToolchainRoot` / `.tools` / `<repo>/riscv32-esp-elf` / `PATH` / `IDF_TOOLS_PATH` /
`~/.espressif` 里找。用 `setup.bat -ToolchainRoot <含 <版本> 子目录的目录>`（或
`-ToolchainBin <含 riscv32-esp-elf-gcc.exe 的目录>`）指一下即可，不会改动任何系统设置。

---

## 11. 许可证

本项目以 **Apache License 2.0** 发布，全文见 [LICENSE](LICENSE)。

`sdk/v5.5.6` 与 `sdk/v6.1.1` 是 ESP-IDF 组件的裁剪副本
（Copyright 2015-2026 Espressif Systems (Shanghai) CO LTD），同样以 Apache-2.0
分发，原始许可证头保留在各文件中；第三方说明见 [NOTICE](NOTICE)。

`tools/setup_deps.ps1` 下载的 cmake / ninja / riscv32-esp-elf 工具链不属于本仓库，
分别遵循其各自的许可证（CMake 为 BSD-3-Clause，Ninja 为 Apache-2.0，
riscv32-esp-elf 为 GPLv3 + GCC Runtime Library Exception 及 binutils/newlib 许可）。
