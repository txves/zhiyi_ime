# 同步与构建

## 上游更新后重新应用

在资源管理器里双击 `fork\sync.bat`（需要 git、gh 已登录；有 g++ 时会多做一次本地运行自检），结束后窗口保留，便于查看结果。等价的命令行：

```
powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -Wait
```

不要直接双击 `sync.ps1`：不带 `-Wait` 只触发构建，而且窗口在结束时立即关闭，看不到结果。

脚本依次完成以下步骤：

1. 取上游；
2. 列出上游这次改动中与管道/互斥体/用户身份相关的文件，供人工核对；
3. 变基补丁提交（冲突时怎么办见 [README 的维护策略](../README.md#维护策略)）；
4. 自检：各补丁的标识还在，上游没有绕开常量另写会话级名字，模拟跨用户的运行测试通过；
5. 推送分支，并补齐构建依赖的备份（见「上游消失时」）；
6. 在 fork 的 CI 上运行上游的 `release-installer.yml`（手动运行只构建、不发布），约 20 分钟；
7. 等构建完成，分 4 MiB 一段、32 个连接并行下载产物（中断后重新运行只补缺的段），解压到 `fork/out/`；
8. 用与上游 verify 作业相同的参数，在本机核验每个文件的校验和与构建来源证明。

其他用法：

- 去掉 `-Wait`：只触发构建，不等待和下载；
- `-NoBuild`：不触发构建；
- `fork\sync.ps1 -RunId <运行编号>`：不同步，只下载并核验某次已有的构建（编号见 Actions 页面的网址）。

## 构建与核验

构建用的是上游原样的 `release-installer.yml`：公开工具链（`scripts/toolchain.lock.json`）、依赖哈希锁定，产物带构建来源证明，并在第二台干净的 runner 上校验过（1.9.6 起工作流新增可选参数 `split_hant`，手动触发默认为 `false`，仍打包内置繁体中文，免单独下载繁体离线包）。脚本下载后已经核验过；也可以自行核对：

```
gh attestation verify <文件> --repo txves/zhiyi_ime --signer-workflow txves/zhiyi_ime/.github/workflows/release-installer.yml
```

也可以从 Actions 页面下载 `zhiyi-windows-release` 产物，但浏览器单连接只有几十 KiB/s，不如用 `-RunId`。

## 下载走代理

下载经过的域名（gh 和 curl 都按环境变量 `HTTPS_PROXY` 走代理，可按域名分流）：`api.github.com` 取下载链接；产物本身在 GitHub Actions 的 Azure 存储上，域名形如 `productionresultssa<数字>.blob.core.windows.net`，数字不固定（这次是 30）。分流规则要精确到这个前缀：后缀 `blob.core.windows.net` 是所有 Azure 存储共用的，微软商店、Defender、Office 以及许多第三方软件的下载都在上面，按后缀匹配会让这些流量全走代理。mihomo（Clash Party 等）的规则：

```yaml
- DOMAIN-REGEX,^productionresultssa\d+\.blob\.core\.windows\.net$,代理组名
```

放在其他规则之前，例如写进 Clash Party 的覆写（YAML），用 `+rules:` 插到订阅规则的最前面。不支持正则的客户端可用 `DOMAIN-KEYWORD,productionresultssa,代理组名`。Windows 更新走 `*.windowsupdate.com`、`*.delivery.mp.microsoft.com`，不会被这条规则匹配。

## 上游消失时

上游仓库被删除、改为私有或停用时，本 fork 仍能继续构建和使用：

- **源码**：fork 的 `main`、`runas-other-user` 和本机克隆都有完整历史。GitHub 删除公开仓库或把它改为私有时，fork 会保留下来，只有整个 fork 网络被下架才会受影响。
- **构建依赖**：`scripts/deps.lock.json` 钉住的文件都按 SHA-256 备份了两份，一份在本机 `fork\mirror\`（git 已忽略），一份在 fork 的 Release [`deps-mirror`](https://github.com/txves/zhiyi_ime/releases/tag/deps-mirror)。它们是：
  - 上游训练的推荐模型（抱抱脸 `zhiyi-ime/zhiyi-zhen-feather-E25M`）；
  - 简体、繁體的 n-gram 语言模型（`dd1000001000/zhiyi_models`）；
  - 倉頡、速成、行列的码表（GitHub 上 rime 和 ibus-table-chinese 的仓库，1.9.0 起）；
  - 语音端点检测模型和中英词汇包（上游 Release）；
  - ONNX Runtime、DirectML、WebView2 SDK 和 NSIS。

  同步脚本每次推送后运行 `fork\mirror_deps.ps1`：上游换了依赖时只下载新的，旧版本在本机和 Release 上都删掉，备份始终只有当前构建要用的这一份（1.9.6 约 192 MB）。`index.tsv` 列出每个哈希对应的文件和原始地址，也可以单独运行这个脚本补齐。
- **上游消失后的操作**：运行 `powershell -ExecutionPolicy Bypass -File fork\mirror_deps.ps1 -UseMirror`。它在工作流的「Restore downloads」前插入一步，把镜像下载到构建缓存目录，并提交这处改动。之后的步骤：
  1. 推送：`git push origin runas-other-user`；
  2. 触发构建：`gh workflow run release-installer.yml --ref runas-other-user -R txves/zhiyi_ime`；
  3. 构建完成后，用 `fork\sync.bat -RunId <运行编号>` 下载并核验。

  同步脚本的其余步骤要从上游取代码，上游消失后无法运行。上游的 `fetch_deps.py` 先按哈希查缓存，命中就不访问原地址。只在上游消失后才改工作流，因为那时上游不再更新，不会产生冲突。
- **已安装的输入法**：模型和词库都在本机，照常使用。失去的只是联网功能：设置里的更新检查失败；翻译、语音模型和词汇包更新这类按钮下载也会失败，已经下载的继续可用。这些按需下载的文件不在锁文件里，没有备份。
