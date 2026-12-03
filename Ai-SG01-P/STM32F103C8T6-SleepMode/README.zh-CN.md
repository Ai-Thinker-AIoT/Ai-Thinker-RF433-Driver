# Ai-SG01-P(PAN3120 + GC1131) on STM32F103C8T6 —— AT 指令固件 + 低功耗

[![English](https://img.shields.io/badge/English-README-green)](README.md)

Ai-SG01-P 的 AT 指令固件，在 P 版原厂工程（`../STM32F103C8T6-AT-Command`）基础上增加了 **MCU 侧低功耗**：原来 72 MHz 空转的 `while(1)` 改成"没事干就睡"，射频与前端可一起关断。

本目录是 Ai-SG01-P AT 固件的低功耗版本。

**默认状态：MCU 不睡，模组处于 `Sleep_Mode`**（等价于 `AT+SLEEPMODE=0`）。AT 指令随时可用；要恢复接收时发 `AT+WAKEUP`。`AT+SLEEPMODE?` 可查看模组当前状态。

**原有 AT 命令与收发逻辑一条没删**，低功耗默认关闭，`AT+LPMODE=0` 就是原厂行为。

- 模组：Ai-SG01-P（PAN3120 + GC1131）
- MCU：STM32F103C8T6，HSE 8 MHz → PLL ×9 → 72 MHz
- 工程：Keil `MDK-ARM/Ai-SG01-P.uvprojx`（Target `Ai-SG01-P-LP`）；命令行用 `build.cmd`
- 命令行产物：`Objects/Ai-SG01-P.elf / .hex / .bin / .map`
- 调试串口：USART1 = PA9 / PA10，115200-8-N-1
- 烧录：ST-Link SWD（PA13 / PA14）

---

## 1. 新增的低功耗 AT 命令

| 命令 | 参数 | 作用 |
|------|------|------|
| `AT+LPMODE?` / `=n` | 0 / 1 / 2 | 0=关闭（原厂行为）；1=WFI（CPU 停，外设与串口保持，**不丢字节**）；2=Stop（DIO8 / UART / RTC 唤醒） |
| `AT+LPPERIOD?` / `=n` | 1–3600 | Stop 下的 RTC 兜底唤醒周期（秒），默认 10 |
| `AT+LPSTAT` | — | 模式、周期、全睡开关、唤醒次数、上次唤醒源 |
| `AT+LPALL?` / `=n` | 0 / 1 | 1=整机全睡（射频 DeepSleep + GC1131 SHUTDOWN + MCU Stop）；0=恢复 |

典型用法：

```
AT+LPMODE=1     → WFI，串口随时可用，mA 级
AT+LPMODE=2     → Stop，收包由 DIO8 唤醒，RTC 兜底
AT+LPALL=1      → 全睡，只剩 RTC / 串口唤醒，目标 µA 级
AT+LPSTAT       → 看唤醒次数与唤醒源
AT+LPALL=0      → 退出全睡
```

## 2. 三种状态的预期电流（3.3 V，实测为准）

| 状态 | 命令 | 板上仍在耗电的部分 | 预期 |
|------|------|--------------------|------|
| 接收常开 + MCU WFI | `AT+LPMODE=1` | 射频 RX + 前端 + 串口 | 10–15 mA（LDO 模式） |
| 接收常开 + MCU Stop | `AT+LPMODE=2` | 射频 RX + 前端 | 9.6 mA + 20 µA 量级 |
| 整机全睡 | `AT+LPALL=1` | 只有 RTC 与 PA10 EXTI | 取决于 GC1131 关断电流，目标 ≤ 30 µA |

只要射频还在收，电流就是 10 mA 量级，MCU 睡不睡只差 20 µA。**想进 µA 级必须走 `AT+LPALL=1`。**

本版本 `lp_mode` 默认是 `LP_MODE_OFF`，**MCU 不进 Stop**，AT 指令随时可用。上电时固件让模组进入 `SLEEP_MODE`（关 DCDC、GC1131 SHUTDOWN、PAN312x Sleep、关 RC 时钟、GPIO 设模拟态）。发 `AT+WAKEUP` 唤醒模组，再用 `AT+SLEEPMODE?` 查状态。`AT+LPMODE` / `AT+LPALL` 命令仍保留，但本版本默认不用。测量时拔掉 ST-Link，避免 USB-TTL 从 PA9/PA10 反向供电。

### 模组电流实测（功耗仪，3.3 V）

功耗仪置于源测量模式、输出 3300 mV，串在模组 VCC 上测得。上表是 MCU 侧命令的**预估电流**，下面两项是**本版本实测值**：

| 状态 | 平均 | 最小 / 最大 | 功率 | 采样窗口 |
|---|---|---|---|---|
| 上电默认 `SLEEP_MODE` | **1.13 mA** | 1.12 / 1.14 mA | 3.73 mW，7.25 µWh | 7 s（100000 次/秒，10 µs 周期） |
| 发 `AT+WAKEUP` 后（`WAKE_UP_READY`） | **1.52 mA** | 1.52 / 1.52 mA | 5.02 mW，69.70 µWh | 50 s（100 次/秒，10 ms 周期） |

![SleepMode 模组电流：平均 1.13 mA](../../Assets/5.png)

![WAKE_UP_READY 模组电流：平均 1.52 mA](../../Assets/6.png)

## 3. 睡眠条件与实现要点

主循环里以下条件全部满足才睡：

```
lp_mode != 0
无待处理 AT 字节（at_cmd_index == 0，串口环形缓冲为空）
无待处理收发标志（xRxDoneFlag / xTxDoneFlag 均为 RESET）
不在唤醒后 500 ms 保持窗口
射频处于接收态（rf_mode == 1 或 4），或已整机全睡
```

发送态（`AT+RWMODE=2/3`）**不会睡**：周期发送依赖软件定时器，睡下去节拍就停，这是有意的取舍。

改动文件只有三个，没有新增应用源文件，应用源文件列表不变：

| 文件 | 改动 |
|------|------|
| `BSP/src/bsp.c` | `bsp_Idle()` 里加 `__WFI()`（原来是空函数） |
| `BSP/inc/bsp.h` | 声明 `SystemClock_Config()` |
| `Core/Src/at_command_firmware.c` | 低功耗模块、4 条 AT 命令、主循环门控、RTC 与 EXTI 中断处理 |

实现要点：

1. Stop 前：PA10 由 UART RX 改 EXTI 下降沿，然后只关 USART1 时钟——**必须保留 GPIOA 时钟**，否则 EXTI 检测不到边沿，串口唤不醒。
2. 进 Stop：`HAL_SuspendTick()` → 设 RTC 闹钟（当前计数 + period 秒）→ `HAL_PWR_EnterSTOPMode(PWR_LOWPOWERREGULATOR_ON, WFI)`。
3. 醒来第一件事 `SystemClock_Config()` 恢复 HSE×9=72 MHz，**之后**才 `USART1_Reinit()`；顺序颠倒串口必乱码。
4. RTC 用 LSI，预分频 39999 得 1 Hz；LSI 漂几个百分点，只作兜底轮询，不作计时。
5. 射频睡眠序列沿用原厂顺序：关 DCDC → 前端 SHUTDOWN → DeepSleep → 延时 120 µs → 关 RC → 芯片 GPIO 全模拟。整机全睡时**每一轮 Stop 都重做一次**，否则唤醒后射频停在 RX，电流降不下去。
6. 全睡唤醒后整段重配：`SPI_Init → DIO8_INPUT → 读 R003 → ClkRcl_Enable → WakeUp_BySpi → Fsk/Radio/Pkt/Crc Init → bsp_InitGC1131 → 恢复 rf_mode`。

## 4. 编译、烧录与验证

### 4.1 命令行（已验证）

在工程根目录运行 `build.cmd`；找不到编译器时用 `-GccPath` 指定。

```bat
build.cmd            :: 增量编译
build.cmd clean      :: 删 Objects 后全量重编
```

等价的手写命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\gcc\build.ps1 -Clean
```

源文件清单共 29 个 C 文件，printf 输出到 USART1。

实测占用：**FLASH 47488 B / 65536 B（72.5%）**，**RAM 4144 B / 20480 B（20.2%）**。

编译日志里还剩几条原 Keil 工程遗留的 `-Wformat` / `-Wmaybe-uninitialized` / `-Wenum-compare` 告警（都在 PAN312x 驱动和配置打印里），不影响链接与运行。

### 4.2 Keil

Keil 打开 `MDK-ARM/Ai-SG01-P.uvprojx`，Target `Ai-SG01-P-LP`，Device `STM32F103C8`。宏 `USE_HAL_DRIVER,STM32F103xB`、8 条包含路径（含 `..\gcc`）、启动文件 `..\gcc\startup_stm32f103xb.s` 与 `..\gcc\syscalls.c`、链接脚本 `..\gcc\stm32f103c8.ld`，链接参数 `-specs=nano.specs -nostartfiles -Wl,--gc-sections -lm`。PAN312x 驱动里已知的告警已在工程 C 参数中屏蔽。

### 4.3 上电验证

1. ST-Link 烧录，上电看启动日志与 GC1131 初始化结果，发 `AT+HELP` 验证基础固件正常。
2. `AT+LPMODE=0` 记录基线电流。
3. `AT+LPMODE=1` 记录，再连发 20 条 AT 确认全部响应。
4. `AT+LPMODE=2` 记录；发一包确认出现 `+EVENT:LP_WAKE:DIO8` 且唤醒计数 +1。
5. `AT+LPPERIOD=10` 静置 1 分钟，RTC 唤醒次数应 ≈ 6。
6. `AT+LPALL=1` 静置 10 分钟记录 µA 级电流，在唤醒窗口内发 `AT+LPALL=0` 恢复。
7. `AT+LPSTAT` 核对唤醒次数与来源。

配套的测试用例（LP-ST 系列）、测量拓扑与记录表放在 `桌面\Ai-SG01-P-低功耗资料\`，不在本工程目录内。

## 5. 引脚

| 信号 | STM32F103C8T6 | 说明 |
|------|---------------|------|
| CSN | PA4 | PAN3120 片选 |
| SCK / MISO / MOSI | PA5 / PA6 / PA7 | SPI1 |
| nRST | PB14 | P 版复位脚（普通版为 PB0） |
| DIO8 / IRQ | PB1 | 中断输入（EXTI1，上升沿） |
| GC1131 CPS | PB0 | 省电/旁路控制 |
| GC1131 CSD | PB11 | 前端使能 |
| GC1131 CTX | PA11（GPIO2） | 收发切换 |
| UART1 | PA9 TX / PA10 RX | Stop 时 PA10 改 EXTI |
| LED | PA8 绿 / PB15 蓝 | 高电平点亮 |
| SWD | PA13 / PA14 | 调试与烧录 |

GC1131 四种模式（`SHUTDOWN` / `RECEIVE` / `TRANSMIT_BYPASS` / `TRANSMIT`）由 `bsp_gc1131.c` 按收发状态切换，低功耗全睡时置 `SHUTDOWN`。

## 6. 目录

```
STM32F103C8T6-SleepMode/
├── Ai-SG01-P.ioc / .mxproject
├── build.cmd                  # 一键编译
├── gcc/                       # 启动文件 / 链接脚本 / syscalls.c / build.ps1
├── MDK-ARM/                   # Ai-SG01-P.uvprojx / .uvoptx（Target Ai-SG01-P-LP）
├── Core/Src/
│   ├── at_command_firmware.c  # AT 固件主体 + 低功耗模块
│   └── stm32f1xx_hal_msp.c / stm32f1xx_it.c / system_stm32f1xx.c
├── BSP/                       # bsp.c（含 __WFI）、bsp_gc1131.c/.h
├── PAN312x/                   # PAN312x 驱动 + HAL 适配（P 版 GPIO 重映射）
├── Drivers/
└── Objects/                   # 构建产物（.gitignore 已忽略）
```

µA 级整机全睡版本见 [`../STM32F103C8T6-DeepSleepMode/`](../STM32F103C8T6-DeepSleepMode/)。

## 7. 其余基础信息

- 与 Ai-SG01 版的差异：多了 GC1131（PA/LNA）；功率上报叠加 `POWER_OFFSET 27` dB；`+POWERSELECT` 同时约束功率档；复位脚 PB14。
- 默认射频参数：490.3 MHz、2FSK、50 kbps、频偏 25 kHz、`POWER_LDO_0402` + `POWER_20dBm`；配置存 Flash `0x0800FC00`（带 CRC）。
- 完整 AT 指令表见仓库根 [`Docs/Ai-SG01-P-AT-Commands.docx`](../../Docs/Ai-SG01-P-AT-Commands.docx)，或在串口发 `AT+HELP` 打印。
- **不要**把本固件烧到普通 Ai-SG01：它会去驱动不存在的 CPS/CSD/CTX 引脚。
- 功率读数 = 芯片设定 + 27 dB 偏移，只适合同型号横向比较，认证测试须用频谱仪实测。
- 无前端版工程见 [`../../Ai-SG01/STM32F103C8T6-AT-Command/`](../../Ai-SG01/STM32F103C8T6-AT-Command/)。
