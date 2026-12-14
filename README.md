# CodexTool

零依赖原生 macOS 刘海屏监控小工具，专为 OpenAI Codex（ChatGPT 桌面端内置 Codex / Codex CLI）设计。纯只读解析本机 `~/.codex/sessions/*.jsonl` 与 `~/.codex/session_index.jsonl`，不拦截网络、不修改客户端。

## 核心功能
- **刘海左侧常驻黑翼**：不挡右侧菜单栏图标、不往下凸出，常驻显示 **任务状态圆点（🟢 运行中 / 🔴 已完成）**、**最新生成速度（`t/s`）** 与 **上下文压缩次数（`压 N`）**。
- **自动过滤后台隐形子代理**：自动跳过 `Guardian review` 等系统内部安全预检子代理日志，只盯你真正对话的主会话。
- **鼠标悬停展开详情**：查看上下文占用进度条、缓存复用率、限额占比、每次压缩的时间与压前 Token 数、近 5 轮均速与最近几轮明细。
- **按会话名称或 ID 切换**：支持自动跟随最新活跃会话，或固定监控最近 5 条会话中的任意一条。
- **截图友好**：窗口层级设为 `NSStatusWindowLevel`（高于菜单栏、低于截图遮罩层），支持直接截入面板内容，且鼠标拖拽框选时防误触展开。

---

## 普通用户怎么用（免开终端，推荐）

1. 打开右侧 **[Releases](https://github.com/andy-sherlock/codextool/releases/latest)** 页面，下载最新的 **`CodexTool-v1.0.2-macOS-universal.dmg`**（同时支持 Apple Silicon M 芯片与 Intel Mac）。
2. 双击打开 `.dmg` 安装包，把 **`CodexTool`** 拖进旁边的 **Applications（应用程序）** 文件夹（也可以直接拖到桌面）。
3. **首次打开**：由于开源工具未购买苹果付费公证，首次请**右键点击 `CodexTool` → 选择「打开」**（或在「系统设置 → 隐私与安全性」里点「仍要打开」），之后每次直接双击即可启动。
4. 抬头看屏幕顶部刘海左侧即可看到实时速度与压缩次数；把鼠标滑到刘海或黑条上会自动展开完整卡片。
5. **开机自启（可选）**：右键点底部 Dock（程序坞）里的 `CodexTool` 图标 →「选项」→ 勾选「在程序坞中保留」和「登录时打开」。

---

## 开发者从源码编译

```bash
git clone https://github.com/andy-sherlock/codextool.git
cd codextool
chmod +x build.sh
./build.sh
```
编译产物位于 `build/CodexTool.app`，同时自动同步部署一份到 `~/Desktop/CodexTool.app`。

### 命令行只读自检
```bash
~/Desktop/CodexTool.app/Contents/MacOS/CodexTool --dump
```
