# ULP RISC-V / LP Core 固件构建（CMake + Ninja）

本工程是一个独立构建 ULP/LP-CORE 协处理器固件的构建系统。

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

`setup.bat` 无参数仅做依赖检查；使用 `setup.bat -Install` 才会自动下载并补全工具链；

```powershell
setup.bat -Install                 # 全部安装
setup.bat -Install -SkipToolchain  # 仅安装 cmake / ninja
setup.bat -ToolchainRoot D:\tools\riscv32-esp-elf   # 使用本地已有的工具链
```

Python 环境需要自行准备，依赖脚本不会自动下载。工具链约 900 MB，下载前会打印体积；
CI 中可用 `setup.bat -Install -Confirm:$false` 非交互执行。国内网络可使用
`-GithubAssets https://dl.espressif.cn/github_assets` 通过镜像下载。

也可以直接使用原生的 CMake 命令：

```powershell
cmake -S . -B build -G Ninja -DULP_CHIP=esp32s3 -DULP_SDK_VERSION=V6
cmake --build build
```

### 示例应用（`src/ulp_riscv_example.c`）

仓库里附带一个最小示例：ULP-RISC-V 每次启动把 `wakeup_count` 加一、采样一次
`BUTTON_GPIO`，每 5 次唤醒通知主 CPU。两个全局变量位于 RTC 内存，会跨唤醒保持，
可通过 `esp32ulp_mapgen.py` 导出符号至主程序编译使用：

```c
extern uint32_t ulp_wakeup_count;   /* build/ulp-riscv.h */
extern uint32_t ulp_button_level;
```

把自己的应用放进 `src/`（或任意目录）即可：

```powershell
build.bat                              # 构建 src/ 里的源码
build.bat -AppSourceDir D:\my-ulp-app  # 构建指定目录下的源码
```

> 示例只针对 ULP-RISC-V（esp32s2/esp32s3）；构建 `lp_core` 芯片时源码里的 `#error`
> 会提示改用 `ulp_lp_core_*` API。

构建产物（`build/`）：

| 文件 | 说明 |
| --- | --- |
| `ulp-riscv.elf` | 可执行文件 |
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

## 2. 构建数据

| 数据 | 来源 | 处理脚本 |
| --- | --- | --- |
| 组件 include 目录、组件依赖图 | `sdk/<版本>/*/CMakeLists.txt` 中的 `idf_component_register()` / `target_include_directories()` | `cmake/scan_components.cmake` |
| ULP 核心源码、链接脚本模板、链接选项、`bin/sym/mapgen` 规则 | `sdk/<版本>/ulp/cmake/IDFULPProject.cmake` | `cmake/sdk_ulp_project.cmake` |
| `CONFIG_*` 宏 | `sdkconfig.defaults` + 芯片覆盖（`cmake/gen_sdkconfig.cmake`） | `cmake/gen_sdkconfig.cmake` |
| 应用源码 | `src/` 下所有 `.c/.S/.s`（`file(GLOB_RECURSE ... CONFIGURE_DEPENDS`）；也可用 `-DULP_APP_SOURCE_DIR` 指定别的目录 | `CMakeLists.txt` |
| 交叉工具链 | 自动探测（见第 6 节） | `cmake/toolchain.cmake` |

### 自动组件扫描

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

## 3. 构建参数

| 新参数（`build.ps1` / CMake）| 默认值 |
| --- | --- |
| `-Chip` / `-DULP_CHIP` `esp32s3` |
| `-SdkVersion` / `-DULP_SDK_VERSION` | `V6`（大版本；也接受 `V5`、精确目录名 `v6.1.1`） |
| `-AppName` / `-DULP_APP_NAME` | `ulp-riscv` |
| `-HwVersion` / `-DULP_HW_VERSION` | 空（`esp32p4` 时按 3 处理） |
| `-Sdkconfig` / `-DULP_SDKCONFIG_FILE` | 空（用工程根目录的 `sdkconfig`） |
| `-AppSourceDir` / `-DULP_APP_SOURCE_DIR` | `src`（仓库自带的最小示例） |
| `-VerboseOutput` / `-DCMAKE_VERBOSE_MAKEFILE=ON` | 关闭 |
| `-Clean` | — |
| `-Target clean` | — |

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
因此建议的做法是让 ULP 构建直接使用用主工程的配置：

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

有关arduino下的使用，一般会有sdkconfig.h文件位于静态库（{chip}/{spi_mode}/{include}/sdkconfig.h），如果你不知道在哪里，可让ai寻找; 此外，由于使用静态库构建，所以设置保留内存的config项不会生效，应直接修改ld脚本的rtc保留内存大小；以及arduino下缺失的ULP/LP-CORE API可从“sdk\vx.x.x\ulp”获得，复制必要文件并修改为arduino库风格库结构即可使用ULP/LP-CORE API控制ULP/LP-CORE，此步骤若不了解同样可交给ai完成；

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

---

## 7. 常见问题

**`esp32p4` / `lp_core` 编译报 `#error "This example targets ULP-RISC-V..."`**
`src/ulp_riscv_example.c` 是 ULP-RISC-V 示例。`lp_core` 目标需要包含
`ulp_lp_core.h` 的应用源码（可用 `-AppSourceDir` 指向，参考
`sdk/<版本>/ulp/lp_core` 与 SDK 的 `examples/system/ulp/lp_core`）；
SDK 侧的源码、include、链接脚本已由组件配置正确生成。

**新增/删除 `src/` 下的源文件**
构建时自动重新配置并纳入（`CONFIGURE_DEPENDS`）。

**只改了一个文件，为什么会重编很多**
只有依赖它的目标会重编；`sdkconfig.h`、组件 CMakeLists、`sdkconfig.defaults`
的变化会触发重新配置，这是预期行为。

**`setup.bat` 说工具链缺失，但我明明装了**
它在 `-ToolchainRoot` / `.tools` / `<repo>/riscv32-esp-elf` / `PATH` / `IDF_TOOLS_PATH` /
`~/.espressif` 里找。用 `setup.bat -ToolchainRoot <含 <版本> 子目录的目录>`（或
`-ToolchainBin <含 riscv32-esp-elf-gcc.exe 的目录>`）指向即可。

---

## 11. 许可证

本项目以 **Apache License 2.0** 发布，全文见 [LICENSE](LICENSE)。

`sdk/v5.5.6` 与 `sdk/v6.1.1` 是 ESP-IDF 组件的裁剪副本
（Copyright 2015-2026 Espressif Systems (Shanghai) CO LTD），同样以 Apache-2.0
分发，原始许可证头保留在各文件中；第三方说明见 [NOTICE](NOTICE)。

`tools/setup_deps.ps1` 下载的 cmake / ninja / riscv32-esp-elf 工具链不属于本仓库，
分别遵循其各自的许可证（CMake 为 BSD-3-Clause，Ninja 为 Apache-2.0，
riscv32-esp-elf 为 GPLv3 + GCC Runtime Library Exception 及 binutils/newlib 许可）。
