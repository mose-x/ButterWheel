# ButterWheel

轻量、单文件的 macOS 滚轮增强工具:丝滑滚动、鼠标方向独立反转、菜单栏常驻,**零依赖**。

中文 · [English](README.md)

[![CI](https://github.com/mose-x/ButterWheel/actions/workflows/ci.yml/badge.svg)](https://github.com/mose-x/ButterWheel/actions/workflows/ci.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

<p align="center">
  <img src="docs/app-icon.png" width="128" alt="ButterWheel 应用图标" />
</p>

## 为什么选 ButterWheel

- **单文件、零依赖。** 一个 `main.swift`,原生 Swift/AppKit。没有 Electron、没有运行时、没有后台守护进程,整个二进制每架构约 180 KB(universal 约 360 KB)。
- **universal 二进制。** 一个包同时支持 Apple Silicon 与 Intel。
- **触摸板完全不受影响。** 只处理*离散*的鼠标滚轮事件;触摸板的连续事件原样放行,手感绝不被改动。
- **辅助功能授权不掉。** ad-hoc 签名绑定固定标识(`com.mose.butterwheel`),重编译或更新二进制后,macOS **不会**再次索要辅助功能权限。
- **丝滑缓动。** 把离散档位变成约 120 fps 的指数缓出像素动画,五档从跟手到极绵,还可用命令行微调。
- **鼠标方向独立反转。** 让鼠标滚轮变“自然方向”,而不牵连触摸板。
- **贴合你的工作流。** 修饰键透传(缩放等)、Fn/Ctrl 横向滚动、按应用排除名单。
- **安静常驻。** 仅菜单栏(不占程序坞)、单实例、开机自启。
- **可复现打包。** 本地构建与干净检出(git/CI)构建产出一致且签名有效的产物。
- **MIT 协议。**

## 功能

| 功能 | 说明 |
|---|---|
| 平滑滚动 | 指数缓出、约 120 fps;五档:极致 30px/30ms · 跟手 45/45 · 标准 60/90 · 软绵 70/160 · 极绵 85/260 |
| 鼠标反转 | 与触摸板无关;默认开启(`--no-invert` 关闭) |
| 修饰键透传 | Shift/⌘/⌥/⌃ + 滚轮原样放行(可开关) |
| Fn/Ctrl 横滚 | Fn 或 Ctrl + 上下滚轮 → 横向滚动(可开关) |
| 排除应用 | 按应用原生放行,菜单里管理 |
| 开机自启 | 用户级 LaunchAgent,无缝接管 |
| 菜单栏 | 启动 / 停止 / 重启、档位、开关、排除、退出 |
| 命令行覆盖 | `--step <像素>` `--tau <毫秒>` `--no-invert` |
| 日志 | `~/Library/Logs/butterwheel.log` |

## 截图

菜单栏水滴描边(模板渲染,自适应浅/深色):

<img src="docs/menubar-preview.png" width="300" alt="浅深底菜单栏水滴" />

## 环境要求

- macOS 13.0 及以上,**Apple Silicon 与 Intel**(一个 universal 二进制两者通吃)。
- **辅助功能**权限(滚动事件 tap 需要)。
- 构建需要:Xcode Command Line Tools(`swiftc`);生成图标需 `python3` + `iconutil`。

## 安装

### 用发布包
下载 `ButterWheel-<ver>-macos-universal.dmg`(或 `.zip`),把 **ButterWheel.app** 拖进 **应用程序**。
由于是 ad-hoc 签名,若 macOS 拒绝打开:
```bash
xattr -dr com.apple.quarantine /Applications/ButterWheel.app
```

### 从源码构建
```bash
./build.sh                 # 产出 ./butterwheel 与 ./ButterWheel.app
# 可选命令行安装:
sudo cp butterwheel /usr/local/bin/ && butterwheel &
```

### 授予辅助功能
系统设置 → 隐私与安全性 → **辅助功能** → 添加/启用 **ButterWheel**。
未授权时每 3 秒重试,授权后自动生效。

## 使用

点菜单栏水滴图标:
- **启动 / 停止 / 重启**滚动引擎。
- **丝滑程度**——五档任选。
- **开机自启**、**修饰键透传**、**Fn/Ctrl左右滚动**——开关。
- **排除应用**——添加当前应用,或移除某项。

命令行覆盖(叠加在已保存设置之上):
```bash
butterwheel --step 60 --tau 90      # 每格像素数、缓动时间常数(毫秒)
butterwheel --no-invert             # 保持传统鼠标方向
```

## 打包

两条路径,签名逻辑同一套:

- **本地** — `./build.sh [arm64|x86_64|universal]`(默认 `universal`):编译、缺图标时生成、稳定身份签名、组装 `ButterWheel.app`。
- **git / 发布** — `./package.sh [version] [arch]`(默认 `universal`):只导出 git 会收录的文件(尊重 `.gitignore`)到干净目录,在其中重建(等价 fresh clone / CI),校验签名,产出 `dist/ButterWheel-<ver>-macos-<arch>.dmg` + `.zip`。

签名要点:
- 裸二进制在隔离临时目录里签,确保 codesign 按纯 Mach-O 处理(不会误把整个目录封成 bundle resources)。
- `.app` 在图标就位后,先签内层可执行文件、再签整包。
- app 图标构建期由 `gen_butter_v2.py` 程序化生成(不提交二进制资产);菜单栏水滴内嵌在 `main.swift`。

### 持续集成(GitHub Actions)

- **`ci.yml`** —— push / PR 到 `main`:shell 语法检查,然后跑 `package.sh`(干净检出 universal 构建 + 签名校验),上传产物。
- **`build.yml`** —— 打 tag `v*`(或手动 `workflow_dispatch`):构建 universal 产物、计算 SHA-256,打 tag 时发布 GitHub Release,附 DMG、zip 与 `sha256sums.txt`。

两者都调用与本地相同的 `package.sh`,保证 CI 与本地构建一致。

### 提交钩子(code-hooks)

ButterWheel 接入 [code-hooks](https://github.com/mose-x/code-hooks):
- **本地钩子** —— `core.hooksPath` 指向 code-hooks 检出。`pre-commit` 校验提交身份并对暂存的 `.swift` 跑 Swift 门槛(`swiftc -typecheck`);`commit-msg` 校验约定式提交信息;`pre-push` 跑 test 阶段。用 `setup-code-hooks.sh` 初始化。
- **CI 兜底** —— `commit-lint` job 在 PR 上复用 code-hooks 的 reusable workflow,`--no-verify` 无法绕过身份/信息规则。

## 项目结构

```
main.swift                 # 整个应用(设置、滚动引擎、事件 tap、菜单栏)
gen_butter_v2.py           # 程序化 app 图标 + 菜单栏水滴生成器
build.sh                   # 本地打包
package.sh                 # git/发布打包(DMG + zip)
packaging/Info.plist       # app bundle 元数据
codesign-requirement.txt   # designated requirement(稳定身份)
.github/workflows/         # CI 与发布流水线
docs/                      # app 图标与菜单栏预览
```

## 协议

[MIT](LICENSE) © 2026 ButterWheel -> Mose-X
