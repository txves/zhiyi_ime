# fork 补丁：runas 其他用户的程序中使用知意输入法

分支 `runas-other-user` = 上游 `main` + 以下提交：

1. **工具提交**：本目录 `fork/`（说明、同步脚本、自检程序），全是新文件，不会与上游冲突。它排在前面，所以变基冲突时这些文件仍在工作区里；
2. **补丁提交**：只改 `shared/include/cxxime/server_launcher.h` 一处；
3. 之后可能还有只改 `fork/` 的文档提交，同样不会冲突。

fork 的 `main` 不做改动，安装和构建都用 `runas-other-user` 分支。

## 问题与改法

知意的 TSF 模块在宿主程序里以**程序自身的用户**连接 `\\.\pipe\<用户名>\ZhiyiIME`。`runas /user:private` 启动的 xxx.exe 因此需要一个以 private 运行的 server。管道按用户名区分，名字本身对得上；真正挡住的是 server 的单实例互斥体 `Local\ZhiyiIME.Server`：

- `Local\` 只按**会话**区分，runas 程序和本用户同处一个会话；
- 本用户的 server 已持有该互斥体（默认 DACL 不授予 private），private 的 server 调用 `CreateMutexW` 时得到 `ERROR_ACCESS_DENIED`，直接退出；
- 输入法按需拉起 server 前也检查这个互斥体，认为“已在运行”，于是不拉起。

补丁把名字改为 `Local\ZhiyiIME.Server.<用户名>`。为了不改上游的各个使用处，`kServerInstanceMutex` 仍是同名常量：它在用到时隐式转换成 `const wchar_t*`。所以上游以后新增的使用处也会自动按用户区分。

## 安全性

- **不新增跨用户通道**：每个用户只连自己的 server，private 的按键、候选、学习数据都在 private 自己的 server 和配置目录里，不经过本用户的进程。如果像“去掉管道用户隔离”那样让 private 连本用户的 server，按键就会跨用户流动；本补丁没有这样做。
- **权限不变**：管道名、管道 ACL、server 的启动路径（HKLM 安装位置）和按需拉起的条件（中完整性、非 AppContainer、非提权）都用上游的实现，一行没动。
- **抢占名字的风险不变**：同一会话里任何进程本来就能抢先创建 `Local\ZhiyiIME.Server` 让 server 起不来，改名后抢占的难度和影响都一样。
- **用户名取法与管道名一致**（`GetUserNameW`）：同一用户、同一会话仍只有一个 server；名字取不到时退回上游的会话级名字。

## 使用

1. 安装本分支构建出的安装程序（见下节；也可以从 Actions 页面下载 `zhiyi-windows-release` 产物，但浏览器单连接只有几十 KiB/s，建议用 `fork\sync.ps1 -RunId <运行编号>`）。构建用的是上游原样的 `release-installer.yml`：公开工具链（`scripts/toolchain.lock.json`）、依赖哈希锁定，产物带构建来源证明，并在第二台干净的 runner 上校验过。下载后可以自行核对：
   `gh attestation verify <文件> --repo txves/zhiyi_ime --signer-workflow txves/zhiyi_ime/.github/workflows/release-installer.yml`
2. 本用户照常使用。在 `runas /user:private /savecred xxx.exe` 启动的程序里切到知意时，输入法会自动以 private 拉起它自己的 server。首次启动要加载模型，需要稍等几秒；也可以先手动启动：
   `runas /user:private /savecred "<安装目录>\zhiyi-server.exe"`。
3. 如果在 xxx.exe 里切不到知意，说明 private 的输入法列表里没有它。Windows 的“设置”程序不能用 runas 打开，改用 PowerShell：先运行 `runas /user:private /savecred powershell`，在打开的窗口里执行（`0804:{CLSID}{配置 GUID}` 是知意的输入法标识，取自 `shared/include/cxxime/text_service_profile.h`）：
   ```powershell
   $l = Get-WinUserLanguageList
   ($l | Where-Object LanguageTag -eq 'zh-Hans-CN').InputMethodTips.Add('0804:{4EAC2DF0-F298-453E-BD4A-B4B3D3579718}{3EF70CBB-AA69-4CBC-B42F-DA5B90FC96F5}')
   Set-WinUserLanguageList $l -Force
   ```
   private 的语言列表里没有“中文(简体，中国)”时，先 `$l.Add('zh-Hans-CN')` 再执行上面第二行。

private 的词库、学习数据、设置放在 private 自己的用户目录下，与本用户的相互独立。

## 上游更新后重新应用

在资源管理器里双击 `fork\sync.bat`（需要 git、gh 已登录；有 g++ 时会多做一次本地运行自检），结束后窗口保留，便于查看结果。等价的命令行：

```
powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -Wait
```

不要直接双击 `sync.ps1`：不带 `-Wait` 只触发构建，而且窗口在结束时立即关闭，看不到结果。

脚本依次完成以下步骤：

1. 取上游；
2. 列出上游这次改动中与管道/互斥体/用户身份相关的文件，供人工核对；
3. 变基补丁提交；
4. 自检：补丁定义还在，上游没有绕开常量另写会话级名字，模拟跨用户的运行测试通过；
5. 推送分支；
6. 在 fork 的 CI 上运行上游的 `release-installer.yml`（手动运行只构建、不发布）；
7. 等构建完成，分 4 MiB 一段、32 个连接并行下载产物（中断后重新运行只补缺的段），解压到 `fork/out/`；
8. 用与上游 verify 作业相同的参数，在本机核验每个文件的校验和与构建来源证明。

其他用法：

- 去掉 `-Wait`：只触发构建，不等待和下载；
- `-NoBuild`：不触发构建；
- `fork\sync.ps1 -RunId <运行编号>`：不同步，只下载并核验某次已有的构建（编号见 Actions 页面的网址）。

下载经过的域名（gh 和 curl 都按环境变量 `HTTPS_PROXY` 走代理，可按域名分流）：`api.github.com` 取下载链接，产物本身在 Azure Blob 上，域名形如 `productionresultssa<数字>.blob.core.windows.net`（这次是 `productionresultssa30`，数字不固定，规则请用关键字 `productionresultssa` 或后缀 `blob.core.windows.net`）。

变基如果冲突，只可能在 `server_launcher.h` 的那一处：保留上游的新内容，再把 `kServerInstanceMutex` 的定义换回补丁版本，然后执行 `git add`、`git rebase --continue`，再重新运行脚本。脚本已开启 `rerere`，同样的冲突第二次会自动解决。

## 已知的副作用（不影响安全）

- 本用户运行安装/升级程序时，如果 private 的 server 还在运行，安装程序先请它退出；超过 5 秒还没退出就会被强制结束，未保存的学习数据可能丢失。升级前在 private 的程序（xxx.exe）里切到知意，右键任务栏上的知意图标选“退出”：这个命令走 private 自己的管道，private 的 server 会保存后退出。
- 本用户在设置里迁移数据文件夹或恢复备份时，会请同一桌面上所有知意 server 保存后退出，private 的也包括在内。下次在 private 的程序里切到知意时会自动重新拉起。
- 设置里的“更新”提示指向上游官方版本。装官方版会覆盖补丁，所以应改为运行上面的同步脚本，再安装它构建出的版本。
