# Ai-SG01-P (PAN3120 + GC1131) on STM32F103C8T6 — AT Firmware + Sleep Mode

[![中文](https://img.shields.io/badge/中文-README-blue)](README.zh-CN.md)

AT command firmware for the Ai-SG01-P module. The STM32 stays fully awake so AT commands are always available; the low-power behaviour is implemented on the **module** (PAN3120 + GC1131).

This folder contains the Ai-SG01-P AT firmware for this low-power variant.

**Default state: MCU awake, module in `Sleep_Mode`** (the equivalent of `AT+SLEEPMODE=0`). AT commands work at any time; use `AT+WAKEUP` to bring the module back to normal reception. `AT+SLEEPMODE?` reports the current module state. For the deeper module state see [`../STM32F103C8T6-DeepSleepMode/`](../STM32F103C8T6-DeepSleepMode/).

- Module: Ai-SG01-P (PAN3120 + GC1131)
- MCU: STM32F103C8T6, HSE 8 MHz → PLL ×9 → 72 MHz
- Project: Keil `MDK-ARM/Ai-SG01-P.uvprojx` (target `Ai-SG01-P-LP`); command line via `build.cmd`
- CLI output: `Objects/Ai-SG01-P.elf / .hex / .bin / .map`
- Debug UART: USART1 = PA9 / PA10, 115200-8-N-1
- Flashing: ST-Link SWD (PA13 / PA14)

---

## 1. New low-power AT commands

| Command | Args | Meaning |
|---------|------|---------|
| `AT+LPMODE?` / `=n` | 0 / 1 / 2 | 0 = off (stock); 1 = WFI (CPU stopped, peripherals and UART alive, **no byte loss**); 2 = Stop (wake by DIO8 / UART / RTC) |
| `AT+LPPERIOD?` / `=n` | 1–3600 | RTC wake-up period in seconds while in Stop, default 10 |
| `AT+LPSTAT` | — | mode, period, all-sleep flag, wake count, last wake source |
| `AT+LPALL?` / `=n` | 0 / 1 | 1 = whole-system sleep (radio DeepSleep + GC1131 SHUTDOWN + MCU Stop); 0 = restore |

```
AT+LPMODE=1     -> WFI, UART always responsive, mA range
AT+LPMODE=2     -> Stop, packet arrival wakes via DIO8, RTC as fallback
AT+LPALL=1      -> everything asleep, target uA range
AT+LPSTAT       -> wake count and wake source
AT+LPALL=0      -> leave all-sleep (send inside the 500 ms wake window)
```

## 2. Expected current in each state (3.3 V, measure to confirm)

| State | Command | Still powered | Expect |
|-------|---------|---------------|--------|
| RX always on + MCU WFI | `AT+LPMODE=1` | radio RX + front end + UART | 10–15 mA (LDO mode) |
| RX always on + MCU Stop | `AT+LPMODE=2` | radio RX + front end | 9.6 mA + ~20 µA |
| Whole system asleep | `AT+LPALL=1` | only RTC and PA10 EXTI | limited by GC1131 shutdown current, target ≤ 30 µA |

While the radio still receives, current stays at the 10 mA level; sleeping the MCU only saves ~20 µA. **uA range requires `AT+LPALL=1`.**

`lp_mode` defaults to `LP_MODE_OFF` in this build: the MCU never enters Stop, so AT commands are always responsive. At boot the firmware puts the module into `SLEEP_MODE` (DCDC off, GC1131 shutdown, PAN312x Sleep, clocks off, GPIOs analog). Use `AT+WAKEUP` to bring the module back, then `AT+SLEEPMODE?` to check its state. The `AT+LPMODE` / `AT+LPALL` commands still exist but are not used by this build. When measuring, disconnect the ST-Link and do not let the USB-TTL adapter back-feed power through PA9/PA10.

### Measured module current (power profiler, 3.3 V)

Measured on the module VCC rail with the profiler in source-measure mode at 3300 mV. The table above lists *estimated* currents for the MCU-side commands; these two figures are **actual measurements** of this build:

| State | Average | Min / Max | Power | Window |
|---|---|---|---|---|
| Boot default `SLEEP_MODE` | **1.13 mA** | 1.12 / 1.14 mA | 3.73 mW, 7.25 µWh | 7 s (100 k samples/s, 10 µs) |
| After `AT+WAKEUP` (`WAKE_UP_READY`) | **1.52 mA** | 1.52 / 1.52 mA | 5.02 mW, 69.70 µWh | 50 s (100 samples/s, 10 ms) |

![SleepMode module current: 1.13 mA average](../../Assets/5.png)

![WAKE_UP_READY module current: 1.52 mA average](../../Assets/6.png)

## 3. Sleep gating and implementation

All of these must hold before the main loop sleeps:

```
lp_mode != 0
no pending AT bytes (at_cmd_index == 0, UART ring empty)
no pending RX/TX flags (xRxDoneFlag / xTxDoneFlag == RESET)
outside the 500 ms post-wake hold-off
radio in receive state (rf_mode == 1 or 4), or whole-system sleep enabled
```

Transmit states (`AT+RWMODE=2/3`) **never sleep** — periodic TX relies on a software timer and would stall.

Only three application files changed for low power; no new application source was added. The application source list is unchanged:

| File | Change |
|------|--------|
| `BSP/src/bsp.c` | `bsp_Idle()` now executes `__WFI()` (was empty) |
| `BSP/inc/bsp.h` | declares `SystemClock_Config()` |
| `Core/Src/at_command_firmware.c` | low-power module, 4 AT commands, main-loop gating, RTC / EXTI handlers |

Key points:

1. Before Stop: PA10 switches from UART RX to EXTI falling edge, then only the USART1 clock is gated. **The GPIOA clock must stay on** — without it the EXTI edge detector is dead and the UART can never wake the part.
2. Enter Stop: `HAL_SuspendTick()` → arm RTC alarm (now + period) → `HAL_PWR_EnterSTOPMode(PWR_LOWPOWERREGULATOR_ON, WFI)`.
3. First thing after wake is `SystemClock_Config()` to restore 72 MHz, **then** `USART1_Reinit()` — reversing the order garbles the UART.
4. RTC runs from LSI (prescaler 39999 → 1 Hz); LSI drifts a few percent, so it is only a fallback poll, not a timebase.
5. Radio sleep keeps the stock sequence: DCDC off → front end SHUTDOWN → DeepSleep → 120 µs delay → RC clock off → all chip GPIO analog. In all-sleep this is **repeated on every Stop cycle**, otherwise the radio would be left in RX after the first wake and the current would never drop.
6. After a whole-system wake the radio is fully re-initialised: `SPI_Init → DIO8_INPUT → read R003 → ClkRcl_Enable → WakeUp_BySpi → Fsk/Radio/Pkt/Crc Init → bsp_InitGC1131 → restore rf_mode`.

## 4. Build, flash and verify

### 4.1 Command line (verified)

Run `build.cmd` from the project root; pass `-GccPath` if the compiler is not found automatically.

```bat
build.cmd            :: incremental build
build.cmd clean      :: wipe Objects and rebuild
```

Equivalent direct call:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\gcc\build.ps1 -Clean
```

The source list contains 29 C files; `printf` output goes to USART1.

Measured footprint: **FLASH 47488 B / 65536 B (72.5%)**, **RAM 4144 B / 20480 B (20.2%)**.

A handful of pre-existing Keil-era warnings remain (`-Wformat`, `-Wmaybe-uninitialized`, `-Wenum-compare`, all inside the PAN312x driver / config print); they do not affect linking or runtime.

### 4.2 Keil

Open `MDK-ARM/Ai-SG01-P.uvprojx`, target `Ai-SG01-P-LP`, device `STM32F103C8`. Defines `USE_HAL_DRIVER,STM32F103xB`, 8 include paths (including `..\gcc`), startup `..\gcc\startup_stm32f103xb.s` plus `..\gcc\syscalls.c`, linker script `..\gcc\stm32f103c8.ld`, and `-specs=nano.specs -nostartfiles -Wl,--gc-sections -lm`. Known warnings from the vendor PAN312x driver are suppressed in the project's C flags.

### 4.3 Bring-up checks

1. Flash with ST-Link; check the boot log and GC1131 init, then `AT+HELP` to confirm the base firmware works.
2. `AT+LPMODE=0` — record baseline current.
3. `AT+LPMODE=1` — record; send 20 AT commands and confirm all respond.
4. `AT+LPMODE=2` — record; send a packet, expect `+EVENT:LP_WAKE:DIO8` and wake count +1.
5. `AT+LPPERIOD=10`, idle one minute; RTC wake count should be ≈ 6.
6. `AT+LPALL=1` — idle ten minutes and record uA-level current; send `AT+LPALL=0` inside a wake window to restore.
7. `AT+LPSTAT` to cross-check count and source.

The matching test cases (LP-ST series), measurement setups and log sheet live in the desktop folder `Ai-SG01-P-低功耗资料\`, not inside this project.

## 5. Pinout

| Signal | STM32F103C8T6 | Note |
|--------|---------------|------|
| CSN | PA4 | PAN3120 chip select |
| SCK / MISO / MOSI | PA5 / PA6 / PA7 | SPI1 |
| nRST | PB14 | P-variant reset (PB0 on the plain board) |
| DIO8 / IRQ | PB1 | interrupt input (EXTI1, rising) |
| GC1131 CPS | PB0 | bypass / power-save control |
| GC1131 CSD | PB11 | front-end enable |
| GC1131 CTX | PA11 (GPIO2) | TX/RX switch |
| UART1 | PA9 TX / PA10 RX | PA10 becomes EXTI in Stop |
| LED | PA8 green / PB15 blue | active high |
| SWD | PA13 / PA14 | debug and flashing |

The four GC1131 modes (`SHUTDOWN` / `RECEIVE` / `TRANSMIT_BYPASS` / `TRANSMIT`) are switched by `bsp_gc1131.c`; whole-system sleep parks it in `SHUTDOWN`.

## 6. Layout

```
STM32F103C8T6-SleepMode/
├── Ai-SG01-P.ioc / .mxproject
├── build.cmd                  # one-shot build
├── gcc/                       # startup / linker script / syscalls.c / build.ps1
├── MDK-ARM/                   # Ai-SG01-P.uvprojx / .uvoptx (target Ai-SG01-P-LP)
├── Core/Src/
│   ├── at_command_firmware.c  # AT firmware core + low-power module
│   └── stm32f1xx_hal_msp.c / stm32f1xx_it.c / system_stm32f1xx.c
├── BSP/                       # bsp.c (__WFI), bsp_gc1131.c/.h
├── PAN312x/                   # PAN312x driver + HAL adaptation (P-variant GPIO remap)
├── Drivers/
└── Objects/                   # build output (git-ignored)
```

For the µA-level whole-system sleep variant see [`../STM32F103C8T6-DeepSleepMode/`](../STM32F103C8T6-DeepSleepMode/).

## 7. Other baseline facts

- Differences vs. Ai-SG01: GC1131 (PA/LNA) present; reported power adds `POWER_OFFSET 27` dB; `+POWERSELECT` also constrains the power step; reset on PB14.
- Default radio settings: 490.3 MHz, 2FSK, 50 kbps, 25 kHz deviation, `POWER_LDO_0402` + `POWER_20dBm`; config stored in Flash `0x0800FC00` with CRC.
- Full AT sheet: [`Docs/Ai-SG01-P-AT-Commands.docx`](../../Docs/Ai-SG01-P-AT-Commands.docx), or `AT+HELP` on the UART.
- **Do not** flash this onto a plain Ai-SG01 — it drives CPS/CSD/CTX pins that do not exist there.
- Power readout = chip setting + 27 dB offset; only for same-model comparison, certification needs a spectrum analyser.
- No-front-end version: [`../../Ai-SG01/STM32F103C8T6-AT-Command/`](../../Ai-SG01/STM32F103C8T6-AT-Command/).
