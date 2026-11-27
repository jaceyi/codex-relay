# Codex Relay

在 Mac 上为 Codex 切换 ChatGPT 默认账号和自定义 API 厂商。勾选想用的模型，重开 Codex 后，就能在新对话的模型菜单里选到它们。

**[下载 macOS 版（ZIP）](https://github.com/jaceyi/codex-relay/releases/latest/download/codex-relay-macos.zip)** · 适用于 macOS 13 及以上，支持 Apple 芯片和 Intel Mac。[查看所有版本](https://github.com/jaceyi/codex-relay/releases)

![Codex Relay 界面预览。左侧显示当前使用的团队网关和切换账号的入口，右侧可勾选模型，已选模型排在最上方。](docs/images/codex-relay.png)

## 安装与使用

1. **安装。** 下载并解压 ZIP，将 `Relay.app` 拖进「应用程序」，双击打开。如果首次启动时 macOS 提示无法验证开发者，可参照 [Apple 的打开说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。
2. **接入厂商。** 点「添加自定义厂商」，填入名称、API 地址和 API Key，点「加载模型」。勾选要用的模型后，点「保存并启用」，完全退出并重新打开 Codex。
3. **切回默认账号。** 在「ChatGPT 默认账号」右侧点「切换」，重开 Codex 即可。

## 开发文档

### 从源码构建

在装有 Apple Command Line Tools 的 Mac 上运行以下命令。构建产物为 `build/Relay.app`，同时包含 arm64 和 x86_64 两种架构。应用使用 SwiftUI 和系统框架，采用本地签名，发布包未经 Apple 公证。

```sh
git clone https://github.com/jaceyi/codex-relay.git
cd codex-relay
./build.sh
```

如果 Command Line Tools 27 编译时提示缺少 `SwiftUIMacros`，且本机也装有 macOS 26.5 SDK，可用 `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ./build.sh` 构建。

### 厂商接口

- 模型发现通过 `GET /models` 完成，认证方式为 Bearer API Key。厂商需要提供兼容 OpenAI Responses 的 `POST /responses`，所选模型应支持流式响应和 Codex 工具调用。
- 公网地址使用 HTTPS，本机服务也支持 HTTP。请填写最终 API 基础地址，例如 `https://api.example.com/v1`。

### 本地配置与凭据

- Codex 配置取自 `$CODEX_HOME/config.toml`，默认是 `~/.codex/config.toml`。切换时先校验 TOML、备份上次配置，再原子替换文件。厂商清单、所选模型目录和备份 `previous-config.toml` 位于 `~/Library/Application Support/RelaySwitch/`。TOML 解析使用 [toml++ 3.4.0（MIT）](Vendor/tomlplusplus/toml.hpp)。
- 每个厂商的 API Key 单独保存在 Relay 数据目录的 `credentials/` 中。密钥是明文文件，权限为 `0600`，目录权限为 `0700`。Codex 的厂商配置只保存文件路径，通过系统自带的 `/bin/cat` 读取密钥。
- 从钥匙串版本升级时，编辑已有厂商，在「连接设置」重新填一次 API Key，加载模型后点「保存并启用」。原有模型勾选会保留。Relay 不再访问旧钥匙串条目。
- 对 `https://api.openai.com/v1` 提供的模型，Relay 按模型 ID 匹配本机 Codex 目录里的推理档位和输入类型。首次使用且尚无缓存时，内置的 GPT-6.2 Astra 条目也支持图片和推理档位选择。

### 测试

```sh
./Tests/run.sh
```

集成测试需要 Python 3 和 PATH 中的 `codex` 命令，使用临时目录和模拟厂商验证模型分页、鉴权失败、配置切换与恢复，以及 Codex 中的模型菜单和流式对话。
