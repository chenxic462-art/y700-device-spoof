# Y700 Device Spoof

面向拯救者 Y700（ARM64 / Android）的轻量级双模式机型伪装开源组件，支持 **Zygisk Lite 纯 Java `Build` 覆写**、**`resetprop` 完整伪装**，以及直接同步上游 [`Seyud/device_faker_config`](https://github.com/Seyud/device_faker_config) 社区 900+ 机型模板库。

> 本仓库仅开源**机型伪装相关源码**（Zygisk 原生模块、Shell 机型引擎与上游机型库拉取解析模块）。

## 核心特性

- **解锁高帧模式（`lite`，默认）**
  - 使用极简 Zygisk API v4 ARM64 原生库（零 `libc++` 运行时依赖、16KB 页对齐、仅依赖 `libc.so`）。
  - 通过 Zygisk Root Companion 读取 `/data/adb/y700_device_spoof/spoof.env`，仅在目标应用进程启动时通过 JNI 覆写 `android.os.Build.*`（兼容 Android 15+ `*_FOR_ATTESTATION` 字段），完成后立即 `dlclose` 卸载自身，不在目标进程常驻内存。
  - **双身份保留**：底层 Native 系统属性（`/dev/__properties__`）与平板特征 `ro.build.characteristics=tablet` 保持原样，从而在平板上兼顾目标手机的高帧率档位与平板原生高分辨率识别。
- **完整伪装模式（`full`）**
  - 结合 Zygisk Java `Build` 与 `resetprop -n` 底层属性族伪装，支持「游戏联动（仅运行期间生效并自动还原）」与「全局保持」两种作用域，并支持「保留平板 1440P」与「同步伪装代号」。
  - 首次修改前自动快照真机原始属性，支持原子回滚与一键恢复真机。
- **上游社区机型库一键同步**
  - 支持直接同步 [`Seyud/device_faker_config`](https://github.com/Seyud/device_faker_config) 发布的单文件聚合模板库 `dist/templates.toml`（900+ 款设备，覆盖 `gaming` / `transcend` / `common` 分类）。
  - 多源自动容灾：`jsDelivr CDN` / `GitHub Raw` / `Gitee 官方镜像`，保留每条模板的 `author` 贡献者署名。

## 目录结构

| 路径 | 说明 |
| --- | --- |
| `zygisk_src/zygisk.hpp` | 官方 Zygisk API v4 头文件（MIT，`topjohnwu/zygisk-module-sample`） |
| `zygisk_src/main.cpp` | 极简 Zygisk Lite + Companion C++ 源码（纯机型伪装） |
| `zygisk_src/build.ps1` | Windows 本地 Android NDK r27d 编译脚本（16KB 对齐、零 C++ 运行时依赖） |
| `scripts/spoof_core.sh` | 机型伪装核心逻辑（精选预设、上游模板、`lite`/`full` 双模式、`resetprop` 快照与守护、上游同步） |
| `scripts/spoof_cli.sh` | 独立可运行的 Android Root CLI 入口（自带互斥锁、原子写入与 JSON 输出） |
| `web/upstream_spoof.js` | 零依赖上游 `dist/templates.toml` 多镜像拉取、解析、筛选与本地缓存模块 |
| `NOTICE` | 完整第三方开源归属、作者署名与许可声明 |
| `LICENSE` | GNU General Public License v3.0 协议全文 |

## 本地编译 Zygisk ARM64 库

1. 下载官方 Android NDK `r27d` 并解压至项目内 `.local/toolchain/android-ndk-r27d/`（不污染系统目录）。
2. 在 Windows PowerShell 中运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\zygisk_src\build.ps1
```

编译产物位于 `zygisk/arm64-v8a.so`，可使用 NDK 附带的 `llvm-readelf -h -l -d --dyn-syms zygisk/arm64-v8a.so` 确认：

- 架构为 `ELF64 AArch64`，4 个 `PT_LOAD` 段对齐 `0x4000`（16KB 页兼容）
- `DT_NEEDED` 仅依赖 `libc.so`，无任何未解析 C++ 运行时符号
- 仅导出 `zygisk_module_entry` 与 `zygisk_companion_entry`

## 独立 CLI 用法示例（Android Root Shell）

```sh
# 查看当前机型伪装状态（单行 JSON）
sh scripts/spoof_cli.sh status

# 启用解锁高帧模式（内置精选机型）
sh scripts/spoof_cli.sh spoof-apply --mode lite --profile oneplus_15 --scope game --keep-tablet 1 --full-fields 0

# 应用上游或自定义机型（支持 device / product / marketname 及模板作者署名）
sh scripts/spoof_cli.sh spoof-apply \
  --mode lite --profile upstream --scope game --keep-tablet 1 --full-fields 1 \
  --manufacturer vivo --brand vivo --model V2546A --device V2546A --product V2546A \
  --marketname 'VIVO iQOO 15 Ultra' --template-id iqoo_15_ultra \
  --template-name 'VIVO iQOO 15 Ultra' --template-author 'GitHub@oTnTo233'

# 同步上游社区机型库（自动轮询 Gitee 镜像 / jsDelivr / GitHub Raw）
sh scripts/spoof_cli.sh spoof-upstream-sync

# 恢复真机型号与全部原始属性
sh scripts/spoof_cli.sh spoof-restore
```

## 来源声明与致谢

本项目在构思、架构与上游数据接入上参考并使用了以下优秀开源项目，特此致谢并保留完整署名与协议声明（详见 [`NOTICE`](NOTICE)）：

| 上游项目 | 原作者 | 开源协议 | 参考与使用范围 |
| --- | --- | --- | --- |
| [Seyud/device_faker](https://github.com/Seyud/device_faker) | Seyud | GPL-3.0 | 致谢其 `v1.0.5` - `v1.4.0` `lite` 纯 Java `Build` 覆写思路与 `v1.7.0+` Companion 配置读取思路（本仓库代码为独立 C++/Shell 实现） |
| [Seyud/device_faker_config](https://github.com/Seyud/device_faker_config) | Seyud 及社区贡献者 | MIT | 上游机型模板库 `dist/templates.toml` 及官方镜像 [gitee.com/Seyud/device_faker_config_mirror](https://gitee.com/Seyud/device_faker_config_mirror)，保留各模板 `author` 作者署名 |
| [topjohnwu/zygisk-module-sample](https://github.com/topjohnwu/zygisk-module-sample) | John "topjohnwu" Wu | MIT | `zygisk_src/zygisk.hpp` 官方 Zygisk API v4 头文件 |

## 开源协议

本仓库代码基于 **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** 开源，完整条款见 [`LICENSE`](LICENSE)。第三方头文件与上游机型模板库仍遵循其各自原始许可协议（见 [`NOTICE`](NOTICE)）。
