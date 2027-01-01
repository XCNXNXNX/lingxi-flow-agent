<div align="center">
<img src="docs/screenshots/icon.png" width="96" alt="灵犀流序">

# 灵犀流序 · Lingxi Flow 2.0

**原生 HarmonyOS 随身 Agent 工作台**

用自然语言对话，让 AI 调用工具，把每一项操作的参数、授权、执行与结果交还给你。

![License](https://img.shields.io/badge/license-MIT-yellow)
![HarmonyOS](https://img.shields.io/badge/HarmonyOS-NEXT-5369D4)
![ArkTS](https://img.shields.io/badge/language-ArkTS-5369D4)
![Stage](https://img.shields.io/badge/2.0-experimental%20source-orange)

</div>

> 2.0 是基于原参赛作品的原生项目重构，现作为 **实验性源码发行版** 发布。[GitHub Releases](https://github.com/XCNXNXNX/lingxi-flow-agent/releases) 提供源码归档。29 项核心回归测试和源文件检查通过；尚未在 DevEco Studio API 24 SDK 上编译、签名或验证手机兼容性，因此 2.0 不提供已验证的 HAP。1.0 历史发行版仍保留。

## 2.0 的工作方式

| 模块 | 能力 |
| --- | --- |
| 工作台 | 最近会话、搜索、模型通道状态、一键创建会话、快速进入文件、知识库和任务 |
| 模型通道 | 多服务商配置、OpenAI 兼容 API、读取模型目录、测试最小聊天请求、下一次发送切换生效 |
| Agent / 对话 | 直接问答与工具模式可切换，按轮次显示真实运行状态，可取消模型请求 |
| 工具确认 | 读取私有数据、网络调用、文件写入、提醒、日历与 MCP 执行前查看完整参数并逐次授权 |
| 任务记录 | 按实际工具结果记录步骤；历史详情、关联会话、计划任务日志、暂停/恢复/取消 |
| 知识库 | 默认关闭资料访问；本地匹配或显式确认向量模式；不再启动即上传文本建索引 |
| 继承能力 | 原有文件沙盒、系统提醒、日历、记忆、JSON 技能包、MCP、语音和可选跨设备协同 |

### 设计取向

借鉴 [DSH Go](https://github.com/ccch1mneyyy/dsh-Go) 的移动端工作台、模型通道、显式审批与任务可见性思路；**灵犀仍然是独立 ArkTS 应用**，不捆绑 DSH 的 Linux 运行时或 SSH 远程终端，也未复制其 AGPL 代码、界面素材或品牌。旧项目的 MIT 许可、包名、数据库与主题偏好均保留。

## 构建与测试

### 1. 核心回归（不需要付费模型）

需要 Node.js 24+。在源码根目录：

```sh
node --test tests/*.test.mjs
```

测试载入实际 `.ets` 的 AgentCore、RunControl、ToolRegistry 和 ApiClient，使用模拟系统接口和模型响应。验证成功/拒绝/停止/重复调用/断流/权限/持久化等场景。**不是 ArkTS 编译或手机实测。**

### 2. 自行尝试原生 HAP 构建

- DevEco Studio（安装 HarmonyOS API 24 SDK；原工程目标 6.1.1(24)，兼容 5.0.0(12)）。
- 在 IDE 打开根目录并同步 ohpm 依赖。
- 默认无签名配置，不要求提供仓库中的占位密码。构建：

  ```sh
  hvigorw assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon
  ```

- 要安装到真机，在 IDE 的 Project Structure → Signing Configs 中配置**自己的**调试/发布证书与 Profile。若要覆盖旧版，需使用相同包名、应用签名及可接受的更高版本号。请先备份重要数据。
- 参考 [官方命令行构建](https://developer.huawei.com/consumer/en/doc/doccenter-deveco-studio/ide-command-line-building-app/) 与 [构建配置](https://developer.huawei.com/consumer/en/doc/doccenter-deveco-studio/ide-hvigor-build-profile-app/)。

### 3. 初次体验

1. 工作台 → 模型通道 → 选服务商、填自己的 Key、模型与 HTTPS Base URL。
2. 点击「测试聊天连接」验证（仅发送短测试消息，可能消耗少量额度）；若服务支持，可读取模型目录。
3. 新建会话，选择纯对话或 Agent。示例：`查一下现在的时间，然后将时间写入 today.txt`。
4. 检查工具名称、风险及参数，点击允许或拒绝。结束后展开工具记录。
5. 任务页 → 记录，可核对历史会话与计划日志。停止不等于撤销已经开始的操作。

## 工程结构

```
entry/src/main/ets/
├── pages/                    # ArkUI 原生工作台、会话、模型通道、任务记录
├── components/ToolApprovalCard.ets
├── engine/
│   ├── RunControl.ets        # 独立执行边界：授权、预算、去重与取消
│   ├── AgentCore.ets         # ReAct 串行工具调度、会话检查点
│   ├── ToolRegistry.ets      # 参数校验、工具启停
│   ├── DatabaseService.ets   # SQLite 会话/计划任务/日志
│   ├── RagService.ets        # 本地关键词与可选向量资料检索
│   └── TaskScheduler.ets     # 应用运行期间轮询，失败自动暂停
├── services/
│   ├── ApiClient.ets         # HTTP / SSE、取消和明确错误
│   ├── EndpointPolicy.ets   # HTTPS / 本地回环策略
│   └── ...                   # 配置、MCP、语音、分布式、技能包
└── tools/                    # 原有系统与文件工具
tests/                        # 真实业务源码 + 模拟平台回归
scripts/                      # 本地验证与构建入口
```

## 数据与边界

- 对话和工具结果存于应用本地数据库；模型请求会发送会话上下文给所选服务商。
- API Key 沿用现有应用私有 Preferences；本版本**未完成系统硬件密钥库迁移**。不在新日志中打印 Key，不在仓库提交签名或真实 Key。
- 私人读取、联网、写入与远程 MCP 均需本次确认，未知工具默认要求确认；纯对话不下发工具。历史记录不会自动重放工具。
- 停止会尝试取消模型 HTTP；已进入系统工具的操作可能无法中断，需核对执行结果。服务商也可能已计费。
- 计划任务在前台运行时轮询，错误暂停，后台不自动授权敏感工具。系统级提醒与计划任务不同，降级的应用内提醒不能保证关掉应用后触发。
- 资料检索默认关闭；本地模式向模型发送命中片段，向量模式可能还向嵌入服务发送源文件文本及查询。跨设备任务进度共享默认关闭。
- 不提供 Root、无障碍接管、任意 Shell 或 SSH；不是 DSH Go 的运行时替代品。

## 文档

- [2.0 设计 · 发布说明](docs/V2-DESIGN.md)
- [2.0 验收清单与测试边界](docs/V2-ACCEPTANCE.md)
- [原版 README 与历史实机截图](docs/v1-README.md)
- [原版项目总览](docs/PROJECT_OVERVIEW.md)

MIT © 2026 Lingxi Flow Team

项目由原个人参赛作品演进。旧版本与提交历史保留。
