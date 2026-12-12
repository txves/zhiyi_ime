# fork 补丁：runas 其他用户的程序中使用知意输入法

分支 `runas-other-user` = 上游 `main` + 以下提交：

1. **工具提交**：本目录 `fork/`（说明、同步脚本、自检程序），全是新文件，不会与上游冲突。它排在前面，所以变基冲突时这些文件仍在工作区里；
2. **补丁提交**：只改 `shared/include/cxxime/server_launcher.h` 一处（见「问题与改法」）；
3. 只改 `fork/` 的文档提交，不会冲突；
4. **选中项配色**、**字号**、**长句候选窗**、**双拼不混简拼**、**微信里候选框固定在串首**五个补丁提交，见「补丁」一节。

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

**核对候选**：`python fork\probe.py <按键> [翻页数=4] [等模型毫秒=600]` 直接连本用户正在运行的 server（命名管道，同 TSF 的能力位），按键后打印每一页候选（`*` 是 AI 推荐），最后清掉输入：不上屏、不学习。例：`python fork\probe.py veuiyigeihjuhbxr 6`。加第 4 个参数（任意）时每键后都刷新一次，模拟真实打字；环境变量 `CTX` 可以给光标前文字。只读 server 的回应，不改任何文件。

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
5. 推送分支，并补齐构建依赖的备份（见「上游消失时」）；
6. 在 fork 的 CI 上运行上游的 `release-installer.yml`（手动运行只构建、不发布）；
7. 等构建完成，分 4 MiB 一段、32 个连接并行下载产物（中断后重新运行只补缺的段），解压到 `fork/out/`；
8. 用与上游 verify 作业相同的参数，在本机核验每个文件的校验和与构建来源证明。

其他用法：

- 去掉 `-Wait`：只触发构建，不等待和下载；
- `-NoBuild`：不触发构建；
- `fork\sync.ps1 -RunId <运行编号>`：不同步，只下载并核验某次已有的构建（编号见 Actions 页面的网址）。

下载经过的域名（gh 和 curl 都按环境变量 `HTTPS_PROXY` 走代理，可按域名分流）：`api.github.com` 取下载链接；产物本身在 GitHub Actions 的 Azure 存储上，域名形如 `productionresultssa<数字>.blob.core.windows.net`，数字不固定（这次是 30）。分流规则要精确到这个前缀：后缀 `blob.core.windows.net` 是所有 Azure 存储共用的，微软商店、Defender、Office 以及许多第三方软件的下载都在上面，按后缀匹配会让这些流量全走代理。mihomo（Clash Party 等）的规则：

```yaml
- DOMAIN-REGEX,^productionresultssa\d+\.blob\.core\.windows\.net$,代理组名
```

放在其他规则之前，例如写进 Clash Party 的覆写（YAML），用 `+rules:` 插到订阅规则的最前面。不支持正则的客户端可用 `DOMAIN-KEYWORD,productionresultssa,代理组名`。Windows 更新走 `*.windowsupdate.com`、`*.delivery.mp.microsoft.com`，不会被这条规则匹配。

变基如果冲突，按冲突的文件在「补丁」一节找到对应的补丁，保留上游的新内容、再把补丁的改动加回去，然后执行 `git add`、`git rebase --continue`，再重新运行脚本。脚本已开启 `rerere`，同样的冲突第二次会自动解决。

## 上游消失时

上游仓库被删除、改为私有或停用时，本 fork 仍能继续构建和使用：

- **源码**：fork 的 `main`、`runas-other-user` 和本机克隆都有完整历史。GitHub 删除公开仓库或把它改为私有时，fork 会保留下来，只有整个 fork 网络被下架才会受影响。
- **构建依赖**：`scripts/deps.lock.json` 钉住的文件都按 SHA-256 备份了两份，一份在本机 `fork\mirror\`（git 已忽略），一份在 fork 的 Release [`deps-mirror`](https://github.com/txves/zhiyi_ime/releases/tag/deps-mirror)。它们是：
  - 上游训练的推荐模型（抱抱脸 `zhiyi-ime/zhiyi-zhen-feather-E25M`）；
  - n-gram 语言模型（`dd1000001000/zhiyi_models`）；
  - 语音端点检测模型和中英词汇包（上游 Release）；
  - ONNX Runtime、DirectML、WebView2 SDK 和 NSIS。

  同步脚本每次推送后运行 `fork\mirror_deps.ps1`：上游换了依赖时只下载新的，旧版本在本机和 Release 上都删掉，备份始终只有当前构建要用的这一份（现在约 130 MB）。`index.tsv` 列出每个哈希对应的文件和原始地址，也可以单独运行这个脚本补齐。
- **上游消失后的操作**：运行 `powershell -ExecutionPolicy Bypass -File fork\mirror_deps.ps1 -UseMirror`。它在工作流的「Restore downloads」前插入一步，把镜像下载到构建缓存目录，并提交这处改动。之后的步骤：
  1. 推送：`git push origin runas-other-user`；
  2. 触发构建：`gh workflow run release-installer.yml --ref runas-other-user -R txves/zhiyi_ime`；
  3. 构建完成后，用 `fork\sync.bat -RunId <运行编号>` 下载并核验。

  同步脚本的其余步骤要从上游取代码，上游消失后无法运行。上游的 `fetch_deps.py` 先按哈希查缓存，命中就不访问原地址。只在上游消失后才改工作流，因为那时上游不再更新，不会产生冲突。
- **已安装的输入法**：模型和词库都在本机，照常使用。失去的只是联网功能：设置里的更新检查失败；翻译、语音模型和词汇包更新这类按钮下载也会失败，已经下载的继续可用。这些按需下载的文件不在锁文件里，没有备份。

## 补丁

除了上面的 runas 补丁，还有五个与 runas 无关的改动。变基冲突时按文件对照：

| 补丁 | 改动的文件 | 冲突时 |
|---|---|---|
| runas：互斥体按用户区分 | `shared/include/cxxime/server_launcher.h` | 保留上游的新内容，再把 `kServerInstanceMutex` 的定义换回补丁里的 `ServerInstanceMutexName` 版本 |
| 选中项配色：内置外观的选中项，深色改为深蓝底、浅色字，浅色改为浅蓝底、深色字 | `ui/src/candidate_window.cc` 的 `immersive_dark_highlight`、`immersive_light_highlight` 和 `theme_for_rendering` | 保留上游的新内容，再把 `theme_for_rendering` 开头不是高对比度时的那几行换回补丁版本 |
| 字号：设置里的“小、中、大”从 12 / 14 / 17 pt 改为 10 / 11 / 12 pt | `settings/lists_view_model.h`、`settings/editor_general_panel.cc` 的 `kFontSmall`、`kFontMedium`、`kFontLarge` | 保留上游的新内容，再把三个常量改回 10、11、12 |
| 长句候选窗：长句只在第一页（前 3 个），比输入长的词全部后移 | `engine/src/engine.cc` 的 `kShownSentences` 与 `move_extra_sentences_back`、`engine/src/later_pages.h/.cc` 的 `is_fork_long_sentence` 与 `PagingAdmission::admit`、`engine/src/pinyin_translator.cc` 的 `bridge_translate` 里 `kForkBridgeLongSentences`、`engine/src/candidate_tiers.h` 的 `kLeadingExtensionWords` | 保留上游的新内容，再把两个常量改回 3、0，把标了 `[fork: runas-other-user]` 的几行加回去 |
| 双拼不混简拼：只在末尾单键（只打了声母）时桥接 | `engine/src/pinyin_translator.cc` 的 `shuangpin_bridge_readings` 里 `spell` 之后那段 `trailing_initial`，标了 `[fork: runas-other-user]` | 保留上游的新内容，再把这段插回 `spell` 之后；上游若已修掉 ty 混出单字的问题，先试上游版本再决定是否丢弃 |
| 微信里候选框固定在串首：经 IMM 兼容层的程序只量一次串首 | `tsf/src/edit_session.cpp` 的 `update_composition_start`、`tsf/src/text_service.h` 的 `composition_start_measured`、`docs/candidate-window.md` | 按上游写法（英文注释），打算提给上游；上游合并后直接丢掉，否则把 `update_composition_start` 开头那个 `if` 加回去 |

**已进上游、fork 不再保留的**：

- **候选框固定在串首**：PR #67 没合，上游参考它改成了默认行为、不设开关（0e034c8），fork 的开关补丁已丢掉。配置里剩下的 `style.candidate_at_composition_start` 不再起作用。
- **斜杠直接打出斜杠**：PR #66 原样合入（041a10a），配置项同为 `engine.slash_symbols`。上游另补了说明：关掉后符号菜单用 `uu` 打开（双拼、五笔按 Shift+U 再按 `u`）。
- **浅色、深色各用一个皮肤**：PR #65 合入（3a04e58），设置界面上游改为“选择皮肤”卡片顶部的“跟随系统的浅色 / 深色”开关（132af3a）。fork 的选中项配色补丁仍保留：皮肤也能做毛玻璃（`"glass": true`）和推荐项颜色（`recommend_start`、`recommend_end`），换成两个皮肤大体能做出来，但选中推荐项上星星的颜色和光晕、未选中推荐项底色的浓淡只能在补丁里单独调。
- 以前的**光标修复**（Edge、Chrome 里候选框跳到拼音串开头）：PR #60 原样合并，上游随后在 5fdf097 里加了最多停 90 ms 的上限，并且猜出来的光标位置不再让候选框停住。fork 里不再单独保留。

**选中项配色**：只改候选框绘制用的颜色，皮肤、高对比度和语音浮窗不变，跟随系统照常切换。上游的选中项是深色外观浅蓝底、深色字，浅色外观蓝底、白字，这里都反过来：

| | 深色外观（`immersive_dark_highlight`） | 浅色外观（`immersive_light_highlight`） |
|---|---|---|
| 选中项 | 深蓝底 `#1A366E`、浅色字 | 浅蓝底 `#B8CFF8`、深蓝黑字 `#0B1A33` |
| AI 推荐项选中时 | 深蓝到深紫 `#3C2A76` 的渐变，星星浅色 | 浅蓝到浅紫 `#D6C6FB` 的渐变，星星深蓝到深紫 |
| AI 推荐项未选中时 | 同一渐变的 40% | 同一渐变的 40% |

**字号**：设置里“字号”的“小、中、大”是 10、11、12 pt（上游 12、14、17 pt）。本机配置是 11 pt，显示为“中”。

**长句候选窗**：打长句时候选框不再被一排长句撑长（横排、屏幕右侧打字时不再被挤得左移或换页）。只是自用的过渡做法，以后再和开发者商量做成选项。

- 整句候选只留前 3 个（`kShownSentences`，上游 5）；空出来的位置是覆盖输入开头的词（`这是`）。每页 5 个时就是 3 句 + 2 个词。
- 长句（拼音组出来、读完整个输入、4 个字以上；学过的、手动排过的不算，见 `is_fork_long_sentence`）只在第一页：第一页多出的直接丢掉，后面的页也不再收（模型整句、双拼桥接的整句、中英混输带汉字的整句 `这UI一个…` 都算；第一页混输占的 1 个位置不变）。上游把多出的挪到最后，并在第 3 页开头再放 3 个，往后翻到的几乎都不对。第 2 页仍以“整句去掉最后一个词”开头，长句可以逐段上屏。不到 4 个字的整句（人名等）照上游挪到后面。
- 双拼末尾单个声母时（`vegewftimksih`）走全拼桥接，它把所有整句排在词前面，常常超过第一页给模型挑的 10 个，第一页丢掉多出的长句后就只剩 3 个。桥接因此最多给 8 个长句（`kForkBridgeLongSentences`），留 2 个位置给词，第一页仍是 3 句 + 2 个词。
- 比输入长的词（打 `buxuyao` 出的 不需要爱情）不再保留前 3 个在原位（`kLeadingExtensionWords`，上游 3），全部排到其他候选之后、生僻字之前；不删，第一页不满时仍用它们补。

**微信里候选框固定在串首**：上游把“候选框左端停在串首”做成默认后，在微信 4.x 里仍跟着光标。微信用 Qt 写，走老的 IMM 接口，经 Windows 的兼容层转到 TSF；兼容层对任何位置都回答程序最后报给它的那一点，打字时程序报的是光标，所以每次重新量到的“串首”都是光标。补丁让这类程序（`context_is_imm_document`）每串只量第一次（写入第一个字之前，正是串首）。代价是这类程序里输入框横向滚动时候选框不跟着左移。

**双拼不混简拼**：上游 b682349 起，双拼输入不超过 6 个键时，除了按两键一个音节读，还把每个键当声母再查一遍（自然码 `ty` 除了 ting 的字，还出 他 天 头 通用 同意，天 后面跟 ☀️）。补丁让双拼完全不按声母混查，只留一种情况：键数为奇数、前面的键全部两两成音节、最后一个键单独（只打了声母，如 `veuivgjuhbx`），这时按“各音节 + 末尾声母”读，长句末尾只打声母仍有整句。代价是双拼下不能再用声母简拼打词（`vg` 不出 中国，`zgrm` 不出 中国人民）。

- 已报上游 issue #68。上游确认了原因，打算这样修：所有键都能成音节时不再出只对应一个键的单字；声母词（同样、同意）只在这个音节的前几个字后面插几个；`vg` 仍能翻到 中国，`zgrm`、`vgrm` 仍首选 中国人民。上游不采用本补丁的规则（全声母、中间夹单键的输入会出不来），也不加开关。
- 上游修好后先试上游版本：`ty` 不再出 他 天 头，但前几个 ting 的字后面仍会插 同样、同意；觉得可以就丢掉本补丁。

### 以后调整配色

颜色写在代码里，配置文件改不了，改完要构建（约 20 分钟）。位置：`ui/src/candidate_window.cc` 的 `immersive_dark_highlight`（深色外观）和 `immersive_light_highlight`（浅色外观）。每个颜色写作 `{红, 绿, 蓝, 不透明度}`，取值都是 0–255：

| 字段 | 含义 |
|---|---|
| `hilited_back` | 选中项底色 |
| `hilited_text` | 选中项文字 |
| `glass.on_highlight_secondary` | 选中项上的序号、注释 |
| `glass.recommend_from`、`glass.recommend_to` | AI 推荐项选中时的渐变：起点、终点 |
| `glass.wash_opacity` | 未选中的 AI 推荐项底色：同一渐变的不透明度（0–1） |
| `glass.star_selected_from`、`glass.star_selected_to` | 选中的 AI 推荐项上的星星 |
| `glass.glow_selected` | 星星的光晕（只有深色外观改了，浅色用上游的） |

补丁没改的颜色，例如未选中项的文字、窗口底色、边框，在上游 `ui/src/candidate_glass.cc` 的 `glass_colors` 和 `glass_theme` 里。要改时不动上游文件，在上面两个函数里加一行同名字段，例如 `t.text = {...};`，变基时就不会冲突。改完提交到 `runas-other-user`，再运行 `fork\sync.bat` 构建、安装。

### 字号在哪里设

- **实际用的字号**：配置文件 `%USERPROFILE%\zhiyi\default.json` 里 `style` 下的 `font_point`（单位 pt，现在是 11，即“中”）。不用构建：在设置里改字号、点「应用」，设置程序经 server 保存，立即生效；直接改文件后，右键任务栏上的知意图标选“退出”，下次打字时 server 按新配置重新启动。
- **设置里“小、中、大”各是几号**：`settings/lists_view_model.h`（新版设置窗口）和 `settings/editor_general_panel.cc`（旧版 Win32 面板）各有一组 `kFontSmall`、`kFontMedium`、`kFontLarge`，两处要一起改，改完要构建。现在是 10、11、12 pt。设置里显示哪一档：不大于“小”显示“小”，不小于“大”显示“大”，其余显示“中”。

## 已知的副作用（不影响安全）

- 本用户运行安装/升级程序时，如果 private 的 server 还在运行，安装程序先请它退出；超过 5 秒还没退出就会被强制结束，未保存的学习数据可能丢失。升级前在 private 的程序（xxx.exe）里切到知意，右键任务栏上的知意图标选“退出”：这个命令走 private 自己的管道，private 的 server 会保存后退出。
- 本用户在设置里迁移数据文件夹或恢复备份时，会请同一桌面上所有知意 server 保存后退出，private 的也包括在内。下次在 private 的程序里切到知意时会自动重新拉起。
- 设置里的“更新”提示指向上游官方版本。装官方版会覆盖补丁，所以应改为运行上面的同步脚本，再安装它构建出的版本。
