<#
  Ai-SG01-P / STM32F103C8T6-DeepSleepMode —— GNU (arm-none-eabi-gcc) 构建脚本
  ---------------------------------------------------------------------------
  与 Keil 工程并存：Keil 用 MDK-ARM\Ai-SG01-P.uvprojx，这里只用命令行产出 hex/bin。
  源文件清单与 Keil 工程保持一致（HAL + BSP + PAN312x + Core），只把 ARM 启动文件
  换成 gcc\startup_stm32f103xb.s。

  用法（在工程根目录）：
    build.cmd                        # 默认配置，全量/增量编译
    build.cmd clean                  # 先删 Objects 再编
    powershell -File .\gcc\build.ps1 -GccPath D:\arm-gnu-toolchain\bin

  产物：
    Objects\Ai-SG01-P.elf / .hex / .bin / .map
#>
param(
    [string]$GccPath = 'D:\arm-gnu-toolchain\bin',

    [switch]$Clean
)

# PowerShell 5.1 在 Stop 模式下会把 GCC 写到 stderr 的告警当成终止错误；
# 下面所有编译/链接调用都用 $LASTEXITCODE 显式判错，因此这里用 Continue。
$ErrorActionPreference = 'Continue'

$proj = Split-Path -Parent $PSScriptRoot          # 工程根（gcc 的上一级）
$objDir = Join-Path $proj 'Objects\obj'

if ($Clean -and (Test-Path $objDir)) { Remove-Item $objDir -Recurse -Force }

$gcc = Join-Path $GccPath 'arm-none-eabi-gcc.exe'
if (-not (Test-Path $gcc)) {
    $cmd = Get-Command arm-none-eabi-gcc.exe -ErrorAction SilentlyContinue
    if ($cmd) { $gcc = $cmd.Source; $GccPath = Split-Path -Parent $gcc }
    else { throw "找不到 arm-none-eabi-gcc.exe：$gcc（用 -GccPath 指定 bin 目录）" }
}
$objcopy = Join-Path $GccPath 'arm-none-eabi-objcopy.exe'
$size    = Join-Path $GccPath 'arm-none-eabi-size.exe'

$incs = @(
    'Core\Inc',
    'Drivers\STM32F1xx_HAL_Driver\Inc',
    'Drivers\STM32F1xx_HAL_Driver\Inc\Legacy',
    'Drivers\CMSIS\Device\ST\STM32F1xx\Include',
    'Drivers\CMSIS\Include',
    'BSP\inc',
    'PAN312x',
    'gcc'
) | ForEach-Object { '-I' + (Join-Path $proj $_) }

$cflags = @(
    '-mcpu=cortex-m3', '-mthumb', '-mfloat-abi=soft',
    '-Os', '-g3', '-std=gnu11',
    '-ffunction-sections', '-fdata-sections', '-fno-common',
    '-Wall', '-Wno-unused-parameter', '-Wno-unused-variable',
    '-Wno-unused-but-set-variable', '-Wno-unused-function',
    '-Wno-unknown-pragmas',
    '-DUSE_HAL_DRIVER', '-DSTM32F103xB'
) + $incs

# ---- 源文件清单（与 MDK-ARM\Ai-SG01-P.uvprojx 一致）-----------------------
$srcs = @(
    'Core\Src\at_command_firmware.c',
    'Core\Src\stm32f1xx_it.c',
    'Core\Src\stm32f1xx_hal_msp.c',
    'Core\Src\system_stm32f1xx.c',
    'BSP\src\bsp.c',
    'BSP\src\bsp_timer.c',
    'BSP\src\bsp_uart.c',
    'BSP\src\bsp_led.c',
    'BSP\src\bsp_flash.c',
    'BSP\src\bsp_gc1131.c',
    'PAN312x\PAN312x_Driver.c',
    'PAN312x\PAN312x_Hal.c',
    'PAN312x\PAN312x_Rf_CTK_Setting.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_cortex.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_dma.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_exti.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_flash.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_flash_ex.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_gpio.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_gpio_ex.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_pwr.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_rcc.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_rcc_ex.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_spi.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_tim.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_tim_ex.c',
    'Drivers\STM32F1xx_HAL_Driver\Src\stm32f1xx_hal_uart.c',
    'gcc\syscalls.c'
) | ForEach-Object { Join-Path $proj $_ }

$asmSrc = Join-Path $proj 'gcc\startup_stm32f103xb.s'

# ---- 编译 -----------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $objDir | Out-Null

$objs = @()
$failed = @()

foreach ($s in $srcs) {
    $rel = $s.Substring($proj.Length).TrimStart('\')
    $obj = Join-Path $objDir (($rel -replace '[\\/]', '_') -replace '\.c$', '.o')
    $objs += $obj
    if ((Test-Path $obj) -and (Get-Item $obj).LastWriteTime -ge (Get-Item $s).LastWriteTime) { continue }

    $out = & $gcc @cflags -c $s -o $obj 2>&1
    if ($LASTEXITCODE -ne 0) {
        $failed += $rel
        Write-Host "  [FAIL] $rel" -ForegroundColor Red
        $out | Where-Object { $_ -match 'error|错误' } | Select-Object -First 12 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkRed }
    } elseif ($out) {
        Write-Host "  [warn] $rel" -ForegroundColor DarkYellow
        $out | Select-Object -First 3 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkGray }
    }
}

$startObj = Join-Path $objDir 'gcc_startup_stm32f103xb.o'
$objs += $startObj
if (-not (Test-Path $startObj) -or (Get-Item $startObj).LastWriteTime -lt (Get-Item $asmSrc).LastWriteTime) {
    $out = & $gcc @cflags -x assembler-with-cpp -c $asmSrc -o $startObj 2>&1
    if ($LASTEXITCODE -ne 0) {
        $failed += 'gcc\startup_stm32f103xb.s'
        Write-Host '  [FAIL] startup_stm32f103xb.s' -ForegroundColor Red
        $out | Select-Object -First 12 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkRed }
    }
}

if ($failed.Count -gt 0) {
    Write-Host ''
    Write-Host ("编译失败 {0} 个文件，已中止链接：" -f $failed.Count) -ForegroundColor Red
    $failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}

# ---- 链接 -----------------------------------------------------------------
$elf = Join-Path $proj 'Objects\Ai-SG01-P.elf'
$map = Join-Path $proj 'Objects\Ai-SG01-P.map'
$ldflags = @(
    '-mcpu=cortex-m3', '-mthumb', '-mfloat-abi=soft',
    '-T', (Join-Path $proj 'gcc\stm32f103c8.ld'),
    '-specs=nano.specs', '-nostartfiles',
    '-Wl,--gc-sections', '-Wl,--print-memory-usage',
    "-Wl,-Map=$map"
)
# _write/_sbrk/_close 等桩由 gcc\syscalls.c 提供，不链接 libnosys。

$out = & $gcc @ldflags @objs -o $elf -lm 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host '链接失败：' -ForegroundColor Red
    $out | Select-Object -First 25 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkRed }
    exit 1
}
$out | Where-Object { $_ -match 'FLASH|RAM|region' } | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }

$hex = [IO.Path]::ChangeExtension($elf, '.hex')
$bin = [IO.Path]::ChangeExtension($elf, '.bin')
& $objcopy -O ihex $elf $hex
& $objcopy -O binary $elf $bin
& $size $elf

Write-Host ''
Write-Host '构建完成：' -ForegroundColor Green
Write-Host ("  {0}" -f $elf)
Write-Host ("  {0}" -f $hex)
Write-Host ("  {0}" -f $bin)
