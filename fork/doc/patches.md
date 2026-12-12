# 自用补丁细节

每个补丁的做法、代价，以及变基冲突时怎么取舍。runas 补丁见 [runas.md](runas.md)。
自用补丁改的行都标了 `[fork: runas-other-user]`、用中文注释；打算提给上游的（微信串首、双拼打全的音节不补全）按上游写法，不加标记。

## 变基冲突时

| 补丁 | 改动的文件 | 冲突时 |
|---|---|---|
| runas：互斥体按用户区分 | `shared/include/cxxime/server_launcher.h` | 保留上游的新内容，再把 `kServerInstanceMutex` 的定义换回补丁里的 `ServerInstanceMutexName` 版本 |
| 选中项配色 | `ui/src/candidate_window.cc` 的 `immersive_dark_highlight`、`immersive_light_highlight` 和 `theme_for_rendering` | 保留上游的新内容，再把 `theme_for_rendering` 开头不是高对比度时的那几行换回补丁版本 |
| 字号 | `settings/lists_view_model.h`、`settings/editor_general_panel.cc` 的 `kFontSmall`、`kFontMedium`、`kFontLarge` | 保留上游的新内容，再把三个常量改回 10、11、12 |
| 长句候选窗 | `engine/src/engine.cc` 的 `kShownSentences` 与 `move_extra_sentences_back`、`engine/src/later_pages.h/.cc` 的 `is_fork_long_sentence` 与 `PagingAdmission::admit`、`engine/src/pinyin_translator.cc` 的 `bridge_translate` 里 `kForkBridgeLongSentences`、`engine/src/candidate_tiers.h` 的 `kLeadingExtensionWords`、`pinyin_translator.cc` 的 `defer_extension_candidates` | 保留上游的新内容，再把两个常量改回 3、0，把标了 `[fork: runas-other-user]` 的几行加回去 |
| 双拼不混简拼 | `engine/src/pinyin_translator.cc` 的 `shuangpin_bridge_readings` 里 `spell` 之后那段 `trailing_initial` | 保留上游的新内容，再把这段插回 `spell` 之后；上游若已修掉 ty 混出单字的问题（issue #68），先试上游版本再决定是否丢弃 |
| 双拼打全的音节不补全 | `engine/src/pinyin_translator.cc` 的 `typed_syllables`、`keep_typed_readings`、`rank_shuangpin_path` 的 `typed` 参数；`engine/src/pinyin_partial_candidates.cc` 的 `readings` | 上游合并后直接丢掉，否则保留上游的新内容，再把 `typed` 的几行加回去 |
| 微信里候选框固定在串首 | `tsf/src/edit_session.cpp` 的 `update_composition_start`、`tsf/src/text_service.h` 的 `composition_start_measured`、`docs/candidate-window.md` | 上游合并后直接丢掉，否则把 `update_composition_start` 里那个 `if` 加回去 |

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
- 长句（拼音组出来、读完整个输入、4 个字以上；学过的、手动排过的不算，见 `is_fork_long_sentence`）只在第一页：第一页多出的直接丢掉，后面的页也不再收（模型整句、双拼桥接的整句、中英混输带汉字的整句 `这UI一个…` 都算；第一页混输占的 1 个位置不变）。上游把多出的挪到最后，并在第 3 页开头再放 3 个，往后翻到的几乎都不对。第 2 页仍以“整句去掉最后一个词”开头，长句可以逐段上屏。不到 4 个字的整句（人名等）照上游挪到后面。
- 双拼末尾单个声母时（`vegewftimksih`）走全拼桥接，它把所有整句排在词前面，常常超过第一页给模型挑的 10 个，第一页丢掉多出的长句后就只剩 3 个。桥接因此最多给 8 个长句（`kForkBridgeLongSentences`），留 2 个位置给词，第一页仍是 3 句 + 2 个词。
- 比输入长的词（打 `buxuyao` 出的 不需要爱情、`qrpn` 出的 全频喇叭）一个也不出：候选的字数不超过输入的音节数，双拼末尾的单个声母算一个音节（`vuq` 仍出 主权）。上游前 3 个留在原位、其余排到最后；这里 `kLeadingExtensionWords` 改为 0，`defer_extension_candidates` 把排到最后的直接丢掉。用户手动排过的词不算。

## 双拼不混简拼

上游 b682349 起，双拼输入不超过 6 个键时，除了按两键一个音节读，还把每个键当声母再查一遍（自然码 `ty` 除了 ting 的字，还出 他 天 头 通用 同意，天 后面跟 ☀️）。补丁让双拼完全不按声母混查，只留一种情况：键数为奇数、前面的键全部两两成音节、最后一个键单独（只打了声母，如 `veuivgjuhbx`），这时按“各音节 + 末尾声母”读，长句末尾只打声母仍有整句。代价是双拼下不能再用声母简拼打词（`vg` 不出 中国，`zgrm` 不出 中国人民）。

- 已报上游 issue #68。上游确认了原因，打算这样修：所有键都能成音节时不再出只对应一个键的单字；声母词（同样、同意）只在这个音节的前几个字后面插几个；`vg` 仍能翻到 中国，`zgrm`、`vgrm` 仍首选 中国人民。上游不采用本补丁的规则（全声母、中间夹单键的输入会出不来），也不加开关。
- 上游修好后先试上游版本：`ty` 不再出 他 天 头，但前几个 ting 的字后面仍会插 同样、同意；觉得可以就丢掉本补丁。

## 双拼打全的音节不补全

上游双拼查常用词索引时，把 `vu'qi` 换成全拼字母串 `zhuqi` 去查。这个索引按全拼的打法建：全拼打到 `zhuqi` 时最后一个音节可能还没打完，所以下面也收了 zhu·qing、zhu·qian、zhu·qiao 的词。双拼两键就是一个完整的音节，于是 `vuqi` 混出 竹签、主桥、竹青、助情、竹琴，翻页还有 主球、竹签儿、祝卿好。

候选学习学到的词也是这样：它们按全拼的规矩匹配，最后一个音节可以没打完，所以 `xi` 出学过的 先、写，`jixu` 翻页后 ji 那部分出 就、见，`qyqi` 出 请求。

补丁在 `rank_shuangpin_path` 里（加入学到的词之后）把这些词去掉，索引快路径和逐路径查字典的慢路径都经过这里：路径的每个音节都是两键打全的（正常或模糊音读法），候选的音节必须从这几个音节开始，例如 `vuqi` 只留 zhu·qi 开头的词。开头几个音节的部分候选（`rank_partial_candidates`）里，学到的词只在读音和字典查到的一致时加入。末尾单键（`vuq`）的路径不检查，仍补全成 主权、朱雀、助情。去掉后一页凑不满时，上游代码会自动转到逐个音节查字典的慢路径，这类输入会稍慢一点。按上游写法，打算提给上游。

## 微信里候选框固定在串首

上游把“候选框左端停在串首”做成默认后，在微信 4.x 里仍跟着光标。微信用 Qt 写，走老的 IMM 接口，经 Windows 的兼容层转到 TSF；兼容层对任何位置都回答程序最后报给它的那一点，打字时程序报的是光标，所以每次重新量到的“串首”都是光标。补丁让这类程序（`context_is_imm_document`）每串只量第一次（写入第一个字之前，正是串首）。代价是这类程序里开始位置在打字途中变了时，候选框的左边不跟着动：输入文字整段挪到下一行（上下仍跟着光标），或单行输入框横向滚动。

按上游写法（英文注释、提交标题 `Area: description`），在微信里试过后提给上游。

## 核对候选（probe.py）

`python fork\probe.py <按键> [翻页数=4] [等模型毫秒=600]` 直接连本用户正在运行的 server（命名管道，同 TSF 的能力位），按键后打印每一页候选（`*` 是 AI 推荐），最后清掉输入：不上屏、不学习。例：`python fork\probe.py veuiyigeihjuhbxr 6`。加第 4 个参数（任意）时每键后都刷新一次，模拟真实打字；环境变量 `CTX` 可以给光标前文字。只读 server 的回应，不改任何文件。
