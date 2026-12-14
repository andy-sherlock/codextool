# codextool（CodexMonitor）

零依赖原生 macOS 刘海屏监控小工具，纯只读解析本机 `~/.codex/sessions/*.jsonl` 与 `~/.codex/session_index.jsonl`。

## 核心功能
- **刘海左侧常驻黑翼**：不挡右侧菜单栏图标、不往下凸出，常驻显示「最新生成速度 (`t/s`)」与「上下文压缩次数」。
- **鼠标悬停展开详情**：查看上下文占用进度条、缓存复用率、限额占比、每次压缩明细、近 5 轮均速与最近几轮速度。
- **按会话名称或 ID 切换**：支持自动跟随最新活跃会话，或固定监控最近 5 条会话中的任意一条。
- **截图友好**：窗口层级设为 `NSStatusWindowLevel`（高于菜单栏、低于截图遮罩层），支持直接截入面板内容，且鼠标拖拽框选时防误触展开。

## 编译与部署
```bash
chmod +x build.sh
./build.sh
```
编译产物位于 `build/CodexMonitor.app`，并自动同步部署一份到 `~/Desktop/CodexMonitor.app`。

## 命令行自检（只读）
```bash
~/Desktop/CodexMonitor.app/Contents/MacOS/CodexMonitor --dump
```
