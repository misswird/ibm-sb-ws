## 本项目由 [Muse](https://muse.ai) 开发 —— Meta 的个人 AI 助手。
### 注册地址 https://linuxone.cloud.marist.edu/
## 运行说明

请按照以下步骤执行安装脚本：

1.  **切换到 root 用户权限：**

    打开您的服务器终端，输入以下命令并按 Enter。

    ```bash
    sudo -i
    ```

    *此命令会将您切换到 root 用户，后续命令将以 root 权限执行。*

2.  **下载并执行安装脚本：**

    ```bash
    bash <(curl -L -s https://raw.githubusercontent.com/misswird/ibm-sb-ws/main/install.sh)
    ```

    更稳妥的做法是先下载、检查内容、再执行：

    ```bash
    curl -L -o install.sh https://raw.githubusercontent.com/misswird/ibm-sb-ws/main/install.sh
    less install.sh
    bash install.sh
    ```

## 安全提示

- 本脚本以 root 权限运行，并会下载执行核心脚本。请先确认你信任脚本来源。
- v1.1 起，核心脚本下载后会做 SHA256 校验，不一致会拒绝执行；上游更新核心脚本后，需同步更新 `install.sh` 顶部的 `SB_SCRIPT_SHA256`。
- 部署过程中输入的密钥（哪吒密钥、Argo 授权、TG Bot Token）只会打码显示，请勿将终端截图（含节点链接）外发。
- Clash 订阅经第三方转换站 api.wcc.best 生成，VMess 链接（含 UUID）会被发送到该站。

## 更新说明

- v1.3（2026-12-08）：仓库改名 ibm-sb-ws（原 ibmf）。
- v1.2（2026-12-08）：移除上游署名，项目由 Muse 开发与维护；优选 IP 默认值精简为单个地址。

- 删除结尾的 `sudo iptables -F`（之前会清空整条防火墙规则）。
- 核心脚本下载后做 SHA256 校验，校验失败拒绝执行；超时从 60 秒放宽到 300 秒（可用 `SB_TIMEOUT_SECONDS` 覆盖）。
- `read_input` 改用 `printf -v` 赋值，不再使用 `eval`；UUID 与端口输入增加格式校验。
- 密钥（哪吒密钥、Argo 授权、TG Bot Token）在回显与配置预览中打码显示。
- 合并推荐安装与非法输入回落的重复流程；Clash 订阅生成前增加第三方转换站提示。

## Star History

<a href="https://www.star-history.com/#misswird/ibm-sb-ws&Timeline">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=misswird/ibm-sb-ws&type=Timeline&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=misswird/ibm-sb-ws&type=Timeline" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=misswird/ibm-sb-ws&type=Timeline" />
 </picture>
</a>
