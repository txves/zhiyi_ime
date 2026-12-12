# 知意输入法 fork（txves/zhiyi_ime）

上游 [dd1000001000/zhiyi_ime](https://github.com/dd1000001000/zhiyi_ime) 加几处自用的改动。起因是在 `runas /user:private` 启动的程序里用知意，分支名由此而来。

## 维护策略

- 分支 `runas-other-user` = 上游 `main` + fork 的提交。fork 的 `main` 不做改动，安装和构建都用 `runas-other-user`。
- fork 的提交有三类：
  1. **工具提交**：`fork/` 目录（说明、同步脚本、自检程序），全是新文件，不会与上游冲突。它排在最前，所以变基冲突时这些文件仍在工作区里；
  2. **补丁提交**：见下面「自用补丁」的表；
  3. **文档提交**：只改 `fork/`，不会冲突。
- 提交标题以 `[fork: runas-other-user]` 开头、用中文。自用补丁改的行标同样的记号、用中文注释；打算提给上游的按上游写法（英文注释），提了以后上游合并就丢掉 fork 的版本。
- **上游更新后**：双击 `fork\sync.bat`。它取上游、变基、自检各补丁还在、推送、在 fork 的 CI 上构建（约 20 分钟）、下载并核验安装程序到 `fork\out\`。用法和选项见 [同步与构建](doc/sync.md)。
- **变基冲突**：按冲突的文件在下表找到补丁，保留上游的新内容，再把补丁的改动加回去（标了 `[fork: runas-other-user]` 的行），然后 `git add`、`git rebase --continue`，再运行一次脚本。各补丁具体怎么取舍见 [补丁细节](doc/patches.md#变基冲突时)。脚本已开启 `rerere`，同样的冲突第二次会自动解决。
- **上游做了同样的事**（合并了 PR，或自己改了）：先试上游版本，可以就丢掉 fork 的补丁，记到下面「推给上游的」表里；补丁带的配置项上游不再认的，从两个用户的 `default.json` 里直接删掉。
- 不装官方版：会覆盖补丁。设置里的“更新”提示指向官方版本，改为运行同步脚本。

## 自用补丁

| 补丁 | 改成什么 | 改的文件 |
|---|---|---|
| runas | server 单实例互斥体按用户区分，runas 启动的程序（另一个用户）也能用知意，各用户只连自己的 server。见 [runas.md](doc/runas.md) | `shared/include/cxxime/server_launcher.h` |
| 选中项配色 | 内置外观的选中项：深色改为深蓝底、浅色字，浅色改为浅蓝底、深色字；AI 推荐项是蓝到紫的渐变 | `ui/src/candidate_window.cc` |
| 字号 | 设置里“小、中、大”改为 10 / 11 / 12 pt（上游 12 / 14 / 17） | `settings/lists_view_model.h`、`settings/editor_general_panel.cc` |
| 长句候选窗 | 整句只留 3 个，长句只在第一页；比输入长的词（`qrpn` 的 全频喇叭）一个也不出 | `engine/src/` 的 `engine.cc`、`later_pages.h/.cc`、`pinyin_translator.cc`、`candidate_tiers.h` |
| 双拼不混简拼 | 双拼只在末尾单键（只打了声母）时按声母查，`ty` 不再混出 他 天 头 | `engine/src/pinyin_translator.cc` |
| 双拼打全的音节不补全 | 两键打全的音节不再当成没打完：`vuqi` 只出 zhu·qi 的词，不再混出 竹签 主桥 竹青，候选学习学到的词也一样（`xi` 不再出 先 写）；末尾单键（`vuq`）照旧补全。按上游写法，打算提给上游 | `engine/src/pinyin_translator.cc`、`engine/src/pinyin_partial_candidates.cc` |
| 微信里候选框固定在串首 | 经 IMM 兼容层的程序（Qt 写的微信 4.x）每串只量一次串首；按上游写法，打算提给上游 | `tsf/src/edit_session.cpp`、`tsf/src/text_service.h`、`docs/candidate-window.md` |

候选核对工具：`python fork\probe.py <按键>`，见 [补丁细节](doc/patches.md#核对候选probepy)。

## 推给上游的

| 编号 | 内容 | 结果 |
|---|---|---|
| PR #60 | Edge、Chrome 里候选框跳到拼音串开头 | 原样合并；上游随后加了最多停 90 ms 的上限，猜出来的光标位置不再让候选框停住（5fdf097）。fork 不再保留 |
| issue #58 | 公开完整安装包的构建流程，用 GitHub Actions 发布 | 上游已做；fork 的构建用的就是上游的 `release-installer.yml` |
| PR #65 | 跟随系统时浅色、深色各用一个皮肤 | 合入（3a04e58），设置界面上游改为“选择皮肤”卡片顶部的“跟随系统的浅色 / 深色”开关（132af3a） |
| PR #66 | 斜杠直接打出斜杠 | 原样合入（041a10a），配置项 `engine.slash_symbols`；关掉后符号菜单用 `uu` 打开（双拼、五笔按 Shift+U 再按 `u`） |
| PR #67 | 打字时候选框固定在串首（开关） | 没合，上游参考它改成默认行为、不设开关（0e034c8）。两个用户配置里的 `style.candidate_at_composition_start` 已删掉 |
| issue #68 | 双拼混简拼（`ty` 混出 他 天 头） | 上游确认、打算修，不采用 fork 的规则。修好后先试上游版本，可以就丢掉「双拼不混简拼」 |
| PR #72 | 微信里候选框固定在串首 | 2026-12-12 提交，待处理。合并后变基会自动跳过 fork 的同内容提交 |
| PR #73 | 双拼打全的音节不补全（含候选学习记下的词） | 2026-12-12 提交，待处理。合并后同上 |

## 其他说明（`fork/doc/`）

- [runas.md](doc/runas.md)：runas 补丁的问题与改法、安全性、使用（private 怎么加输入法）、已知的副作用；
- [sync.md](doc/sync.md)：同步脚本的步骤和选项、构建核验、下载走代理、上游消失时怎么继续构建；
- [patches.md](doc/patches.md)：各补丁的做法与代价、变基冲突时怎么取舍、配色和字号怎么调、候选核对工具。
