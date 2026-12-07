#requires -Version 5.1
# SPDX-License-Identifier: GPL-3.0-or-later

$ErrorActionPreference = 'Stop'

$project = Split-Path -Parent $PSScriptRoot
$toolchain = Join-Path $project '.local\toolchain'
$ndkBin = Join-Path $toolchain 'android-ndk-r27d\toolchains\llvm\prebuilt\windows-x86_64\bin'
$compiler = Join-Path $ndkBin 'aarch64-linux-android29-clang++.cmd'
if (-not [IO.File]::Exists($compiler)) {
    throw '请将官方 Android NDK r27d 解压到项目内的 .local/toolchain/android-ndk-r27d。'
}

$buildTemp = Join-Path $toolchain ('zygisk-build-' + [Guid]::NewGuid().ToString('N'))
$pending = Join-Path $buildTemp 'arm64-v8a.so'
$targetDir = Join-Path $project 'zygisk'
$output = Join-Path $targetDir 'arm64-v8a.so'
[IO.Directory]::CreateDirectory($buildTemp) | Out-Null
[IO.Directory]::CreateDirectory($targetDir) | Out-Null

$previous = @{}
foreach ($name in @('TEMP', 'TMP', 'TMPDIR')) {
    $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    [Environment]::SetEnvironmentVariable($name, $buildTemp, 'Process')
}

try {
    $compilerArgs = @(
        '-std=c++20'
        '-O2'
        '-fPIC'
        '-shared'
        '-fvisibility=hidden'
        '-fvisibility-inlines-hidden'
        '-fno-exceptions'
        '-fno-rtti'
        '-fno-threadsafe-statics'
        '-nostdlib++'
        '-ffunction-sections'
        '-fdata-sections'
        '-Wl,--gc-sections'
        '-Wl,--as-needed'
        '-Wl,--no-undefined'
        '-Wl,-z,max-page-size=16384'
        '-Wl,--exclude-libs,ALL'
        '-s'
        (Join-Path $PSScriptRoot 'main.cpp')
        '-o'
        $pending
    )
    & $compiler @compilerArgs
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($pending)) {
        throw "Zygisk ARM64 编译失败，退出码 $LASTEXITCODE。"
    }
    if ([IO.File]::Exists($output)) {
        [IO.File]::Replace($pending, $output, [NullString]::Value)
    } else {
        [IO.File]::Move($pending, $output)
    }
    Write-Output "已生成 $output"
} finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
    [IO.File]::Delete($pending)
    if (-not [IO.Directory]::EnumerateFileSystemEntries($buildTemp).GetEnumerator().MoveNext()) {
        [IO.Directory]::Delete($buildTemp)
    }
}
