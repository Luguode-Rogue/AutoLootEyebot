# AutoLootEyebot 1.4.5 · CommonLibF4

眼球机自动搜刮，收集区域物资及附近尸体上的战利品。

[下载 MO2 安装包](https://github.com/Luguode-Rogue/AutoLootEyebot/raw/refs/heads/commonlibf4/Packages/AutoLootEyebot-1.4.5-CommonLibF4-1.10.163.zip) · [原版源码](https://github.com/Luguode-Rogue/AutoLootEyebot/tree/main)

仅支持 Windows x64《辐射 4》1.10.163.0 和 F4SE 0.6.23。请用 MO2 安装 Packages 下的 ZIP，避免同时启用旧版 DLL。未进行游戏内验收。

## 迁移范围

插件入口、版本识别与模块基址改用 [Dear-Modding-FO4/CommonLibF4](https://github.com/Dear-Modding-FO4/commonlibf4/tree/c6f81190cfba97e83751748bcef41dbaf831808a)。使用 CommonLibF4 注册 Papyrus 函数和提交主线程任务。保留 F4SE SDK 的潜在函数返回、数组封送和对象布局。游戏中启用 AutoLootEyebot.esp，并保留原有 Papyrus Common Library、Garden of Eden 和 MCM 依赖。

自定义地址和内存布局仍限定在经典版。NG 和 AE 不受支持。CommonLibF4 静态链接，无需单独安装该库。

## 搬尸回弹修复（源码，未包含在上方 1.4.5 安装包中）

需要经典版 Address Library 的 version-1-10-163-0.bin。首次物理更新后，若已到达过目标的尸体躯干回到原位，插件会按原姿态整体平移该尸体的布娃娃刚体。沿用原有两次整批观察，不增加逐具等待。AutoLootEyebot-batch.log 的 correction 记录处理原因，submittedBodies 表示提交给引擎的刚体数。是否到位仍以最终引用和躯干位置判断，实际交互由玩家验收。

## 从源码构建

使用带 C++23 支持的 MSVC x64、Windows SDK、xmake 3.x 和 PowerShell 7.4 或更新版。首次配置需要下载依赖。克隆 commonlibf4 分支后，在仓库根目录初始化固定版本的子模块。

    git submodule update --init --recursive

设置环境变量 F4SE_SRC，指向 F4SE 0.6.23 源码的 src 目录（含 common 和 f4se 子目录）。

使用 .NET Framework 4.x 和 Creation Kit 编译脚本。设置 PAPYRUS_COMPILER 指向包含 PCompiler.dll 和 PapyrusAssembler.exe 的目录。PAPYRUS_IMPORTS 为分号分隔的脚本导入目录，需包含 Institute_Papyrus_Flags.flg。另需原版、F4SE、Papyrus Common Library、Garden of Eden 和 MCM 的脚本源码导入路径。将 FO4_DATA 指向包含 Fallout4.esm 的游戏 Data 目录，并将 Python 3 加入 PATH。

运行以下命令。构建脚本只写入本工程，在 Packages 生成带配置和说明的 ZIP。

    pwsh -File ./build.ps1

依赖许可及例外条款见 vendor/commonlibf4 及其 lib/commonlib-shared 目录中的 LICENSE、EXCEPTIONS。构建包附带这些文件。源码见 https://github.com/Luguode-Rogue/AutoLootEyebot/tree/commonlibf4 。
