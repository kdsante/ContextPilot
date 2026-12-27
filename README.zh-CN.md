<p align="center"><img src="docs/images/icon.png" width="80" alt=""></p>
<h1 align="center">ContextPilot</h1>
<p align="center"><strong>在 Mac 菜单栏查看每条 Codex 对话用了多少上下文。</strong><br>
用量达到你设的比例，这一轮正常结束时，小窗会主动提醒。</p>
<p align="center">简体中文 · <a href="README.md">English</a> · <a href="#从源码构建">从源码构建</a> · <a href="#开始使用">开始使用</a> · <a href="#本地数据">本地数据</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <img src="docs/images/zh/demo.gif" width="420" alt="勾选离线地图，把项目的 80% 改成单条 90%。用量达到 92% 后，轮末弹出提醒，点查看定位到黄底行。">
  <br><sub>14 秒演示。原生界面使用虚构项目和用量，光标与转场为演示标注。</sub>
</p>

## 开始使用

ContextPilot 是独立的 macOS 菜单栏应用，首次打开默认显示英文。点小窗顶部的「中文」即可切换，点「English」可以切回。应用会在本机记住你的选择。它只读本地记录，不占用新的会话、Bot 或模型额度，也不会自动压缩、暂停或续写。

1. **选对话。** 展开「选择区」，点项目名查看对话，勾一条就开始监测。勾项目右侧的框，会跟随当前和以后新增的可监测对话。可以单独排除某一条。
2. **定比例。** 默认全局 85%。在「已监测」里点项目或工作区的提醒标签可统一设置。点对话名，在本行下展开「单独设置」。单条优先，其次是项目或工作区，最后是全局。选「跟随」即可恢复继承。
3. **等提醒。** 达到阈值的行会变黄。新的正常轮末仍达标时会弹出独立提醒，主窗收起时也能看到。点「查看」定位到这条对话，点「关闭」只关掉本次提醒。

只想看用量时，关闭全局提醒开关。在「已监测」里，只有取消右侧勾选才会停止监测单条。收起后点菜单栏的仪表图标可重新打开，点「退出」停止程序。

<details>
<summary>查看静态截图，含选择区、单条提醒和深色模式</summary>

| 选择区 | 行内设置 |
| --- | --- |
| <img src="docs/images/zh/select.png" width="350" alt="订阅整个项目或勾选其中一条对话"> | <img src="docs/images/zh/rule.png" width="350" alt="仅为离线地图设置 90% 的提醒阈值"> |

| 浅色 | 深色 |
| --- | --- |
| <img src="docs/images/zh/panel.png" width="350" alt="四条对话按项目分组"> | <img src="docs/images/zh/dark.png" width="350" alt="深色外观下的三种提醒来源"> |

<p align="center"><img src="docs/images/zh/alert.png" width="306" alt="92% 的独立提醒，阈值为 90%"></p>

| 达到阈值 | 点击查看 |
| --- | --- |
| <img src="docs/images/zh/pending.png" width="350" alt="黄底行前出现圆点"> | <img src="docs/images/zh/highlight.png" width="350" alt="箭头指向触发提醒的对话"> |

</details>

## 从源码构建

本仓库仅提供源码和构建脚本，没有发布预编译应用或安装包。

**运行条件**　使用 macOS 14 或更高版本。需要系统路径下的 `/usr/bin/python3`（3.9+，含 sqlite3）和 `/usr/bin/sandbox-exec`。部分 Mac 需安装 Xcode 命令行工具。沙箱工具已弃用，将来可能缺失。无需安装第三方 Python 包。

在 GitHub 上选择 **Code → Download ZIP**，解压后在包含 `build.sh` 的目录打开终端。安装带 Swift 编译器与 macOS SDK 的 Xcode 命令行工具，在干净的源码目录里运行以下命令。测试使用临时目录与虚构记录，最后一条命令才会启动应用并访问当前账户的本地记录。

```sh
/usr/bin/python3 -I -B test.py
sh build.sh
open build/ContextPilot.app
```

同一账户的副本共用设置和运行锁，请先退出已运行的版本。应用仅使用临时签名，没有 Developer ID 签名或 Apple 公证。若 macOS 阻止打开，请保留系统安全设置。

**可选步骤**　若要在本机制作同时包含 Apple Silicon 和 Intel 版本的镜像，请另用一份干净的源码目录。命令会在 `build/` 下生成应用和 DMG，并输出 SHA-256。详见[安装说明](docs/Install.txt)。

```sh
sh build.sh universal
sh package.sh
```

## 用量为什么和预期不同？

- **用量怎么算？** 小窗约每 3 秒刷新一次。用量取最近一次有效的 `last_token_usage.total_tokens` 除以 `model_context_window`。这个数字只反映上下文占用，与计费额度分开。
- **为什么不能勾选？** 只有桌面目录标题、找不到对应本地记录的对话会标为「无本地用量」。程序不会估算它的百分比。项目归属依据本地目录和项目元数据，可能与客户端侧栏不同。
- **为什么显示用量未知？** 新一轮、压缩后的新样本尚未到达，或记录不可读、格式改变时都可能出现。长于 1 MiB 的单行事件会跳过。
- **为什么变黄却没有弹窗？** 黄底可依据最近有效样本显示。启动只建立基线，不补发历史提醒。请检查总开关与单条静音。只有监测期间的新一轮正常结束，且有有效的达标样本，才会入队。失败、中断、压缩后缺少新样本均不会触发。连续提醒可能合并。

## 本地数据

- 为了显示选择区，应用会读取候选对话的标题、项目与时间等元数据，包括未勾选项。来源为 `~/.codex/` 下的 `session_index.jsonl`、`state_5.sqlite`、`sqlite/codex.db`。
- 仅扫描选中和随项目订阅的本地对话记录。解析器从 `sessions/` 的 JSONL 字节流中提取事件类型、状态、时间、用量和窗口大小，跳过消息正文与工具参数的值。后台进程通过沙箱禁止联网及写入 `~/.codex`。
- 界面语言、记录相对路径、标识与提醒规则保存在 `~/Library/Application Support/ContextPilot/progress.json`。首次启动可能迁移临时目录里的旧设置，已有笔记字段会保留。请勿分享这些文件。**标题本身可能包含提示词片段**，共享屏幕时请留意小窗和提醒。

这是独立工具，与 Codex 客户端分开运行。[MIT 许可证](LICENSE)。
