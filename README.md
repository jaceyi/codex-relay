# Relay

一个用于 macOS 的原生 Codex 模型切换器。支持 Apple 芯片和 Intel Mac，最低系统为 macOS 13。界面使用 SwiftUI，运行时只依赖系统框架。关闭窗口即可退出。

## 使用

1. 在 macOS 上运行 `./build.sh`，将生成的 `build/Relay.app` 放入「应用程序」并打开。点整行「添加自定义厂商」进入连接设置。添加和编辑都在原窗口内完成，可拖动标题栏或页面标题区移动窗口。
2. 填写厂商名称、API 基础地址（例如 `https://api.example.com/v1`）和该厂商的 API Key。点「加载模型」进入模型列表，勾选需要的模型，点「保存并启用」。
3. 完全退出并重新打开 Codex，在新对话的模型菜单中选择。第一次保存时，排在最前的勾选项是默认模型。以后可通过厂商右侧的「…」修改列表。
4. 要切回，在「ChatGPT 默认账号」右侧点「切换」，然后重新打开 Codex。已有 ChatGPT 登录可以继续使用。如果其他工具已经移除了登录凭据，需要在 Codex 里重新登录一次。

厂商需要提供 Bearer API Key 认证、OpenAI 格式的 `GET /models` 和兼容 Codex 工具调用及流式输出的 `POST /responses`。模型列表可以包含多个类别，勾选前请确认模型支持 Responses。工具使用文本能力作为第三方模型的默认设置。公网服务使用 HTTPS，本机服务也支持 HTTP。URL 发生跳转时会提示填写最终地址。

## 配置与密钥

- 使用 `$CODEX_HOME/config.toml`，未设置时使用 `~/.codex/config.toml`。如有多套配置，Relay 与 Codex 应使用同一个目录。
- 只改动当前路由、相关模型偏好以及本工具生成的厂商条目。写入前验证 TOML，将上一次配置保存在 `~/Library/Application Support/RelaySwitch/previous-config.toml`，再原子替换文件。配置刷新后以 Codex 实际文件为准。
- 密钥存储在 macOS 钥匙串。Codex 通过当前安装位置中的 Relay 程序读取所选厂商密钥。移动应用后，重新保存并启用厂商即可更新路径。刷新模型和复制密钥会先静默读取。系统需要确认时，可点「授权并刷新」或「授权并复制」，也可在连接设置中重新填写密钥。同一编辑窗口内会临时复用已读取的密钥。编辑厂商时，在「连接设置」的 API Key 右侧点「复制」即可复制上次保存的密钥。也可以在「钥匙串访问」的「登录」钥匙串中搜索 Relay 或厂商名称。
- 工具不会写入 Codex 的登录文件。若发现旧的 API Key 登录，切回默认账号时会选择 ChatGPT 登录方式。
- 厂商清单和所选模型目录位于 `~/Library/Application Support/RelaySwitch/`。移除当前厂商会先切回默认账号。配置备份可能包含原先由其他工具写入的私密设置，文件权限仅限当前用户。
- 切换仅针对这台 Mac 上使用该用户配置的 Codex 客户端。单独指定的项目配置、命名配置或组织策略可能有更高优先级。

## 编译与测试

安装 Apple Command Line Tools（Swift 6.3 工具链已验证），在本目录执行：

```sh
./build.sh
```

生成 `build/Relay.app`，包含 arm64 和 x86_64 两种架构，使用本地签名。分发版本未经过 Apple 开发者公证。

```sh
./Tests/run.sh
```

测试需要 Python 3 及 PATH 中的 Codex。测试使用临时 Codex 目录、本地 HTTP 厂商和虚构的密钥命令。它检查远程分页、鉴权失败、配置往返、账号文件保留、损坏配置保护，以及 Codex 的模型菜单数据和完整 Responses 流式对话。测试通过的本机 Codex 版本为 0.169.1。

可以在有图形登录会话的 Mac 上执行 `python3 Tests/keychain_access.py build/Relay.app`，用自动清理的临时钥匙串条目验证授权读取和静默拒绝。

钥匙串由独立的 RelayKeychain 组件访问。仅修改界面并使用相同工具链重建时，该组件保持相同签名指纹。旧版本创建的条目或重新锁定的钥匙串可能需要首次授权。Codex 后台读取需要该组件已获访问权限。

TOML 解析使用 toml++ 3.4.0（MIT）。源码与许可证位于 `Vendor/tomlplusplus/toml.hpp`。
