# runas 补丁：在 runas 其他用户的程序里用知意

补丁只改 `shared/include/cxxime/server_launcher.h` 一处。

## 问题与改法

知意的 TSF 模块在宿主程序里以**程序自身的用户**连接 `\\.\pipe\<用户名>\ZhiyiIME`。`runas /user:private` 启动的 xxx.exe 因此需要一个以 private 运行的 server。管道按用户名区分，名字本身对得上；真正挡住的是 server 的单实例互斥体 `Local\ZhiyiIME.Server`：

- `Local\` 只按**会话**区分，runas 程序和本用户同处一个会话；
- 本用户的 server 已持有该互斥体（默认 DACL 不授予 private），private 的 server 调用 `CreateMutexW` 时得到 `ERROR_ACCESS_DENIED`，直接退出；
- 输入法按需拉起 server 前也检查这个互斥体，认为“已在运行”，于是不拉起。

补丁把名字改为 `Local\ZhiyiIME.Server.<用户名>`。为了不改上游的各个使用处，`kServerInstanceMutex` 仍是同名常量：它在用到时隐式转换成 `const wchar_t*`。所以上游以后新增的使用处也会自动按用户区分。

上游若换了用法，可能要多补一种转换：1.9.3 起 `server/src/main.cc` 写 `std::wstring instance_mutex = kServerInstanceMutex;`，只有 `const wchar_t*` 的转换编不过，补丁因此加了到 `std::wstring` 的转换。这种情况变基时不报冲突，要到编译才发现；自检程序 `fork/verify_runas_patch.cc` 里列了上游现有的各种写法。

## 安全性

- **不新增跨用户通道**：每个用户只连自己的 server，private 的按键、候选、学习数据都在 private 自己的 server 和配置目录里，不经过本用户的进程。如果像“去掉管道用户隔离”那样让 private 连本用户的 server，按键就会跨用户流动；本补丁没有这样做。
- **权限不变**：管道名、管道 ACL、server 的启动路径（HKLM 安装位置）和按需拉起的条件（中完整性、非 AppContainer、非提权）都用上游的实现，一行没动。
- **抢占名字的风险不变**：同一会话里任何进程本来就能抢先创建 `Local\ZhiyiIME.Server` 让 server 起不来，改名后抢占的难度和影响都一样。
- **用户名取法与管道名一致**（`GetUserNameW`）：同一用户、同一会话仍只有一个 server；名字取不到时退回上游的会话级名字。

## 使用

1. 安装 fork 构建出的安装程序（构建、下载、核验见 [同步与构建](sync.md)）。
2. 本用户照常使用。在 `runas /user:private /savecred xxx.exe` 启动的程序里切到知意时，输入法会自动以 private 拉起它自己的 server。首次启动要加载模型，需要稍等几秒；也可以先手动启动：
   `runas /user:private /savecred "<安装目录>\zhiyi-server.exe"`。
3. 如果在 xxx.exe 里切不到知意，说明 private 的输入法列表里没有它。Windows 的“设置”程序不能用 runas 打开，改用 PowerShell：先运行 `runas /user:private /savecred powershell`，在打开的窗口里执行（`0804:{CLSID}{配置 GUID}` 是知意的输入法标识，取自 `shared/include/cxxime/text_service_profile.h`）：
   ```powershell
   $l = Get-WinUserLanguageList
   ($l | Where-Object LanguageTag -eq 'zh-Hans-CN').InputMethodTips.Add('0804:{4EAC2DF0-F298-453E-BD4A-B4B3D3579718}{3EF70CBB-AA69-4CBC-B42F-DA5B90FC96F5}')
   Set-WinUserLanguageList $l -Force
   ```
   private 的语言列表里没有“中文(简体，中国)”时，先 `$l.Add('zh-Hans-CN')` 再执行上面第二行。

private 的词库、学习数据、设置放在 private 自己的用户目录下（`C:\Users\private\zhiyi\`），与本用户的相互独立。

## 已知的副作用（不影响安全）

- 本用户运行安装/升级程序时，如果 private 的 server 还在运行，安装程序先请它退出；超过 5 秒还没退出就会被强制结束，未保存的学习数据可能丢失。升级前在 private 的程序（xxx.exe）里切到知意，右键任务栏上的知意图标选“退出”：这个命令走 private 自己的管道，private 的 server 会保存后退出。
- 本用户在设置里迁移数据文件夹或恢复备份时，会请同一桌面上所有知意 server 保存后退出，private 的也包括在内。下次在 private 的程序里切到知意时会自动重新拉起。
- `Local\ZhiyiIME.Settings.Instance`、`Local\ZhiyiIME.DataMove`、`Local\ZhiyiIME.ProblemLog` 仍保持上游的会话级命名：两个用户不会同时打开各自的设置窗口或并发迁移数据目录，但不会阻塞打字或跨用户泄露数据。
