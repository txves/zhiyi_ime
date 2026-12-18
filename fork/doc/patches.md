# 自用补丁细节

每个补丁的做法、代价，以及变基冲突时怎么取舍。runas 补丁见 [runas.md](runas.md)。
自用补丁改的行都标了 `[fork: runas-other-user]`、用中文注释；打算提给上游的按上游写法，不加标记（现在没有）。

## 变基冲突时

| 补丁 | 改动的文件 | 冲突时 |
|---|---|---|
| runas：互斥体按用户区分 | `shared/include/cxxime/server_launcher.h` | 保留上游的新内容，再把 `kServerInstanceMutex` 的定义换回补丁里的 `ServerInstanceMutexName` 版本 |
| 选中项配色 | `ui/src/candidate_window.cc` 的 `immersive_dark_highlight`、`immersive_light_highlight` 和 `theme_for_rendering` | 保留上游的新内容，再把 `theme_for_rendering` 开头不是高对比度时的那几行换回补丁版本 |
| 字号 | `settings/lists_view_model.h`、`settings/editor_general_panel.cc` 的 `kFontSmall`、`kFontMedium`、`kFontLarge` | 保留上游的新内容，再把三个常量改回 10、11、12 |
| 长句候选窗 | `engine/src/engine.cc` 的 `kShownSentences` 与 `move_extra_sentences_back`、`engine/src/later_pages.h/.cc` 的 `is_fork_long_sentence` 与 `PagingAdmission::admit`、`engine/src/shuangpin_bridge.cc` 的 `bridge_translate` 里 `kForkBridgeLongSentences`、`engine/src/candidate_tiers.h` 的 `kLeadingExtensionWords`、`pinyin_translator.cc` 的 `defer_extension_candidates` | 保留上游的新内容，再把两个常量改回 3、0，把标了 `[fork: runas-other-user]` 的几行加回去。`move_extra_sentences_back` 里上游 1.8.3 起有“同音整句每种读音最多 3 句”（`repeated`），挪到后面的那一行（`extra.push_back`）仍要先判断 `is_fork_long_sentence`，长句丢掉 |
| 双拼不混简拼 | `engine/src/shuangpin_bridge.cc` 的 `shuangpin_bridge_readings` 里 `spell` 之后那段 `trailing_initial` | 保留上游的新内容，再把这段插回 `spell` 之后（上游 #68 的修法较宽，保留本补丁） |
| 大写字母直接上屏 | `engine/src/ascii_composer.cc` 的 `process_inline_ascii_composition` 空闲分支里 `if (normalized && !english_words)` 那段，及其参数 `english_words`（头文件里默认 `true`）；`engine/src/engine.cc` 调用处传的开关 | 与 PR #88 相同。上游合并了就丢掉；冲突时保留上游的新内容，再把这三处加回去 |

## 选中项配色

只改候选框绘制用的颜色，皮肤、高对比度和语音浮窗不变，跟随系统照常切换。上游的选中项是深色外观浅蓝底、深色字，浅色外观蓝底、白字，这里都反过来：

| | 深色外观（`immersive_dark_highlight`） | 浅色外观（`immersive_light_highlight`） |
|---|---|---|
| 选中项 | 深蓝底 `#1A366E`、浅色字 | 浅蓝底 `#B8CFF8`、深蓝黑字 `#0B1A33` |
| AI 推荐项选中时 | 深蓝到深紫 `#3C2A76` 的渐变，星星浅色 | 浅蓝到浅紫 `#D6C6FB` 的渐变，星星深蓝到深紫 |
| AI 推荐项未选中时 | 同一渐变的 40% | 同一渐变的 40% |

**为什么不改用皮肤**：上游合入 PR #65 后，浅色、深色可以各用一个皮肤。皮肤也能做毛玻璃（`"glass": true`）和推荐项颜色（`recommend_start`、`recommend_end`），换成两个皮肤大体能做出来；但选中推荐项上星星的颜色和光晕、未选中推荐项底色的浓淡只能在补丁里单独调。补丁只改一个函数，一直没冲突过，先留着。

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

## 字号

设置里“字号”的“小、中、大”是 10、11、12 pt（上游 12、14、17 pt）。本机配置是 11 pt，显示为“中”。

### 字号在哪里设

- **实际用的字号**：配置文件 `%USERPROFILE%\zhiyi\default.json` 里 `style` 下的 `font_point`（单位 pt，现在是 11，即“中”）。不用构建：在设置里改字号、点「应用」，设置程序经 server 保存，立即生效；直接改文件后，右键任务栏上的知意图标选“退出”，下次打字时 server 按新配置重新启动。
- **设置里“小、中、大”各是几号**：`settings/lists_view_model.h`（新版设置窗口）和 `settings/editor_general_panel.cc`（旧版 Win32 面板）各有一组 `kFontSmall`、`kFontMedium`、`kFontLarge`，两处要一起改，改完要构建。现在是 10、11、12 pt。设置里显示哪一档：不大于“小”显示“小”，不小于“大”显示“大”，其余显示“中”。

## 长句候选窗

打长句时候选框不再被一排长句撑长（横排、屏幕右侧打字时不再被挤得左移或换页）。只是自用的过渡做法，以后再和开发者商量做成选项。

- 整句候选只留前 3 个（`kShownSentences`，上游 5）；空出来的位置是覆盖输入开头的词（`这是`）。每页 5 个时就是 3 句 + 2 个词。
- 上游 1.8.3（#80）另加了“同一种读音的整句最多 3 句，其余放到后面”（`kSentencesPerReading`，`move_extra_sentences_back` 的 `repeated`）。实际按本补丁：第一页最多 3 个整句。上游这条只在整句多于 3 个时才可能起作用，而多于 3 个的已被本补丁截掉，所以它不会先触发；代码留着只为少改上游、以后少冲突。
- 长句（拼音组出来、读完整个输入、4 个字以上；学过的、手动排过的不算，见 `is_fork_long_sentence`）只在第一页：第一页多出的直接丢掉，后面的页也不再收（模型整句、双拼桥接的整句、中英混输带汉字的整句 `这UI一个…` 都算；第一页混输占的 1 个位置不变）。上游把多出的挪到最后，并在第 3 页开头再放 3 个，往后翻到的几乎都不对。第 2 页仍以“整句去掉最后一个词”开头，长句可以逐段上屏。不到 4 个字的整句（人名等）照上游挪到后面。
- 双拼末尾单个声母时（`vegewftimksih`）走全拼桥接，它把所有整句排在词前面，常常超过第一页给模型挑的 10 个，第一页丢掉多出的长句后就只剩 3 个。桥接因此最多给 8 个长句（`kForkBridgeLongSentences`），留 2 个位置给词，第一页仍是 3 句 + 2 个词。
- 比输入长的词（打 `buxuyao` 出的 不需要爱情、`qrpn` 出的 全频喇叭）一个也不出：候选的字数不超过输入的音节数，双拼末尾的单个声母算一个音节（`vuq` 仍出 主权）。上游前 3 个留在原位、其余排到最后；这里 `kLeadingExtensionWords` 改为 0，`defer_extension_candidates` 把排到最后的直接丢掉。用户手动排过的词不算。

## 双拼不混简拼

上游 b682349 起，双拼输入不超过 6 个键时，除了按两键一个音节读，还把每个键当声母再查一遍（自然码 `ty` 除了 ting 的字，还出 他 天 头 通用 同意，天 后面跟 ☀️）。补丁让双拼完全不按声母混查，只留一种情况：键数为奇数、前面的键全部两两成音节、最后一个键单独（只打了声母，如 `veuivgjuhbx`），这时按“各音节 + 末尾声母”读，长句末尾只打声母仍有整句。代价是双拼下不能再用声母简拼打词（`vg` 不出 中国，`zgrm` 不出 中国人民）。

- 上游 1.8.2 修了 issue #68（43636a7）：键全部成对时不再出只对应一个键的单字，但前 7 个 ting 的字后面仍插 3 个声母词（`ty` 第 2 页：同样 同意 体验）；`vg` 仍能翻到 中国，`zgrm` 仍出 中国人民。
- 2026-12-13 用户决定保留本补丁：全拼里 `ty` 只能是简拼，双拼里两键就是一个音节，不宜放简拼。上游 1.8.2 把桥接从 `pinyin_translator.cc` 搬到 `shuangpin_bridge.cc`，补丁随之移过去，规则不变。
- 字母词：双拼自己能整个读出的（小鹤 `upj` 的 U盘）照常出；上游桥接夹在句子中间的字母词（我用U盘）出不来。

## 大写字母直接上屏

上游中文模式空闲时按 Shift+字母，会开始一个保留大小写的组合（`docs/ascii-composer.md` 的内联 ASCII）：候选框弹出来，里面没有候选；按空格上屏时再跟一个空格（`A` + 空格 → `A `），回车才原样上屏。补丁在没开英文单词联想时让这个字母直接上屏，不进候选框，后面的字母照常是拼音。已提给上游（PR #88），fork 用的就是 PR 的版本：`process_inline_ascii_composition` 加参数 `english_words`（默认 `true`），Engine 传英文模式单词补全的开关，关着时空闲分支直接上屏，判断条件只在上游原处写一次。

- 开关：设置“英文输入”为“只打字母”（`english.word_mode` 为 false；或隐藏项 `english.completion_in_ascii` 为 false，与英文模式单词补全的开关相同）时生效；选“单词联想”时照上游进组合。
- 注意：上游的单词补全只在英文模式里有，中文模式下开着单词联想，Shift+H 再打 ell 也只是一个没有候选的 `Hell`，不会给出 Hello。
- 只改“中文模式、空闲、没开 CapsLock、按着 Shift 打字母”这一种情况。打拼音中途的 Shift+字母（字面字母、大写辅助码）、双拼和五笔的 Shift+U / Shift+V（U、V 模式，在这之前处理）、CapsLock（用户配置为切换英文）、英文模式都不变。
- 原样上屏，不转全角，不触发联想（中文模式只有选了候选才联想），不进英文单词记忆。
- 不用“开组合后马上按回车上屏”的办法：组合上屏的内容按英文单词参与自动空格（`engine.auto_space`，上游默认开），连按 Shift+P、Shift+P 会变成 `P P`。
- 上游 #39 的处理不受影响：Shift+字母仍先交给程序，程序当快捷键用了，输入法就不管。

## 核对候选（probe.py）

`python fork\probe.py <按键> [翻页数=4] [等模型毫秒=600]` 直接连本用户正在运行的 server（命名管道，同 TSF 的能力位），按键后打印每一页候选（`*` 是 AI 推荐），最后清掉输入：不上屏、不学习。例：`python fork\probe.py veuiyigeihjuhbxr 6`。加第 4 个参数（任意）时每键后都刷新一次，模拟真实打字；环境变量 `CTX` 可以给光标前文字。只读 server 的回应，不改任何文件。
