# DeskBridge

DeskBridge 是基于 [RustDesk](https://github.com/rustdesk/rustdesk) 的 Windows 远程桌面客户端修改发行版，以 GNU Affero 通用公共许可证第三版（AGPL-3.0）开源发布。

- 当前版本：**1.1.8**（Windows 11 x64）
- 源代码：<https://github.com/b6al82cr/deskbridge>
- 发行页：<https://github.com/b6al82cr/deskbridge/releases>
- 许可证全文：[LICENCE](LICENCE)（AGPL-3.0）
- 修改声明：[NOTICE.txt](NOTICE.txt)

## 开源与许可证

DeskBridge 是 RustDesk 的修改分发版本。RustDesk 版权所有 © 2026 Purslane Tech Pte. Ltd.，以 AGPL-3.0 授权；DeskBridge 的修改同样以 AGPL-3.0 授权。

依据 AGPL-3.0，本仓库提供与 1.1.8 安装包对应的完整源码：

- 包含本分发版的全部修改，以及构建所需的 `flutter_rust_bridge` 生成桥接文件（`flutter/lib/generated_bridge*.dart`、`src/bridge_generated*.rs`）；
- 包含修改过的 `libs/hbb_common` 源码（基于上游 <https://github.com/rustdesk/hbb_common> 提交 `fae47e024dd83cef6aaecde0aa7d11731df11649`，`libs/hbb_common` 已直接纳入本仓库，不再作为外部子模块）；
- 安装包与安装目录内附带 `LICENCE` 与 `NOTICE.txt`；
- 应用内「设置 → 关于」提供项目源码、发行页、AGPL-3.0 许可证及本发行版源码（`v1.1.8` 标签）链接。

完整修改清单见 [NOTICE.txt](NOTICE.txt)。本软件按“现状”提供，不附带任何担保；详见 AGPL-3.0。

## 1.1.8 主要改动

- 隐私模式增强：默认纯黑防窥画面、鼠标键盘活动提示动画、会话工具栏防窥提示，以及独立设置的防窥退出密码（退出防窥模式需验证该密码）。
- 被控端音频静音选项（`mute_host_audio`）与鼠标滚轮反向选项改为在被控端生效。
- 会话体验：TCP 隧道文案、会话数与“关闭所有连接”按钮、一次性密码复制、退出会话后恢复被控端分辨率、一键 SSH。
- 构建与架构：UDP 媒体中继试验特性 `udp-media-relay`、UDP 传输与流控改进、Windows 桌面界面与设置页整理。
- 打包：Windows 11 x64 安装包版本号、文件版本信息与关于页版本号统一为 1.1.8。

## 从源码构建（Windows x64）

环境依赖与上游 RustDesk 相同，详见 <https://rustdesk.com/docs/en/dev/build/>。本发行版使用的工具链为：

- Rust 1.90（`x86_64-pc-windows-msvc`）
- Flutter 3.24.5（Dart 3.5.4）
- Visual Studio 2022 Build Tools（MSVC v143）与 Windows SDK 10.0.26100
- LLVM 15（`LIBCLANG_PATH` 指向含 `libclang.dll` 的目录）
- vcpkg，静态库 `libvpx`、`libyuv`、`opus`、`aom`（`x64-windows-static`），设置 `VCPKG_ROOT`
- NSIS 3.10（生成安装包）

构建 Rust 核心（release DLL）：

```powershell
cargo build --release --lib --features flutter,hwcodec,vram,udp-media-relay
```

构建 Flutter Windows 桌面端（生成 `flutter/build/windows/x64/runner/Release/data/app.so` 等）：

```powershell
cd flutter
flutter build windows --release --no-pub
```

本仓库已包含手写的生成桥接文件，可直接编译；如修改了 FFI 接口，请按上游方式重新运行 `flutter_rust_bridge_codegen` 同步生成文件。

生成 NSIS 安装包时，通过 `/DSOURCE_DIR` 指定安装载荷目录（包含 `DeskBridge.exe`、`librustdesk.dll`、`data\`、`WindowInjection.dll`、`LICENCE`、`NOTICE.txt` 等文件）：

```powershell
makensis /DSOURCE_DIR=<payload> /DICON_FILE=<icon> /DOUT_FILE=DeskBridge-1.1.8-Windows11-x64-Setup.exe res\deskbridge-installer\DeskBridge-Setup.nsi
```

## 上游与致谢

- 上游项目：[RustDesk](https://github.com/rustdesk/rustdesk)，版权所有 © 2026 Purslane Tech Pte. Ltd.
- 上游许可：[GNU Affero General Public License v3.0](https://www.gnu.org/licenses/agpl-3.0.html)
- DeskBridge 的相对修改与修改日期记录在 [NOTICE.txt](NOTICE.txt) 中。

---

DeskBridge is a modified distribution of RustDesk, licensed under AGPL-3.0. The complete corresponding source for version 1.1.8 is available in this repository; see [NOTICE.txt](NOTICE.txt) for the list of changes and [LICENCE](LICENCE) for the license text. Provided without warranty.
