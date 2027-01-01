# 自用补丁细节

每个补丁的做法、代价，以及变基冲突时怎么取舍。runas 补丁见 [runas.md](runas.md)。
自用补丁改的行都标了 `[fork: runas-other-user]`、用中文注释；打算提给上游的按上游写法，不加标记（现在没有）。

## 变基冲突时

| 补丁 | 改动的文件 | 冲突时 |
|---|---|---|
| runas：互斥体按用户区分 | `shared/include/cxxime/server_launcher.h` | 保留上游的新内容，再把 `kServerInstanceMutex` 的定义换回补丁里的 `ServerInstanceMutexName` 版本。不冲突也可能编不过：上游换了用法时要补转换（见 [runas.md](runas.md#问题与改法)） |
| 选中项配色 | `ui/src/candidate_window.cc` 的 `immersive_dark_highlight`、`immersive_light_highlight` 和 `theme_for_rendering` | 保留上游的新内容，再把 `theme_for_rendering` 开头不是高对比度时的那几行换回补丁版本 |
| 长句候选窗 | `data/default.json` 的 `shown_sentences`、`long_input_syllables`、`lattice.longer_words`，`engine/include/cxxime/lattice_config.h` 的 `longer_words`，`engine/src/engine.cc` 的 `move_extra_sentences_back` 与 `translate_later_page`、`engine/src/later_pages.h/.cc` 的 `is_fork_long_sentence` 与 `PagingAdmission`、`engine/src/shuangpin_bridge.cc` 的 `bridge_translate` 里 `kForkBridgeLongSentences`、`engine/src/candidate_tiers.h` 的 `kLeadingExtensionWords`、`pinyin_translator.cc` 的 `defer_extension_candidates` | 保留上游的新内容，再把配置项改回 3、0、0（含 `lattice_config.h`），`kLeadingExtensionWords` 改回 0，把标了 `[fork: runas-other-user]` 的几行加回去。`move_extra_sentences_back` 里挪到后面的那一行（`extra.push_back`）仍要先判断 `is_fork_long_sentence`，长句丢掉；`translate_later_page` 保留辅助码（含 1.9.6 `first_page.entries.front().aux_reading`）和首页未显示完长句的放行 |
| 双拼不混简拼 | `engine/src/lattice_source.cc` 的 `options.initials`（1.9.5+ 默认候选搜索）、`engine/src/engine.cc` 的 `own_word_request` 与 `learned_words_recent_use`、`engine/src/shuangpin_bridge.cc` 的 `shuangpin_bridge_readings` 里 `spell` 之后那段 `trailing_initial`（旧路径 `classic`） | 保留上游的新内容（含 1.9.6 `tables->initials_apart`），把三处 `options.initials` 改回 `&& !...initials_kept`，再把 `shuangpin_bridge.cc` 的那段插回 `spell` 之后（上游 #68 与 1.9.6 `initials_apart` 仍保留纯声母词，保留本补丁） |

## 选中项配色

只改候选框绘制用的颜色，皮肤、高对比度以及语音条、改错窗口、语言提示等其他弹窗不变（保持上游蓝色），跟随系统照常切换。注：`ui/src/mixed_layout.cc` 用 `hilited_back` 加 56 透明度绘制中英混输的焦点与改动底色，深色外观换深蓝 `#1A366E` 后会较淡（暂未单改该文件）。上游的选中项是深色外观浅蓝底、深色字，浅色外观蓝底、白字，这里都反过来：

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

## 字号在哪里设

没有补丁，用上游 1.9.3 起的六档：特小 10、小 12、中 14、大 17、特大 20、超大 25 pt。实际用的字号是配置文件 `%USERPROFILE%\zhiyi\default.json` 里 `style` 下的 `font_point`（单位 pt），可以写六档以外的数，例如现在的 11，设置里显示为“小”。在设置里改字号、点「应用」立即生效；直接改文件后，右键任务栏上的知意图标选“退出”，下次打字时 server 按新配置重新启动。

## 长句候选窗

打长句时候选框不再被一排长句撑长（横排、屏幕右侧打字时不再被挤得左移或换页）。只是自用的过渡做法，以后再和开发者商量做成选项。

- 整句候选只留前 3 个；空出来的位置是覆盖输入开头的词（`这是`）。每页 5 个时就是 3 句 + 2 个词。个数用上游 1.9.1 的配置项，补丁只改 `data/default.json` 里 `engine` 的默认值：`shown_sentences` 5→3，`long_input_syllables` 4→0（上游对 4 个音节以上、打全了的输入只放 1–2 句，0 是关掉）。注：1.9.5 新路径下若首页没有部分词补位（如辅助码模式），会照上游用剩余整句补满一页。
- 想更短：在自己的 `default.json` 里写 `engine.long_input_syllables` 为 4，不用构建。打全的长句第一页通常只剩 1 句（`vegewftimksi`：这个问题貌似 | 这个问题 | 这个 | 这 | 这歌）；末尾落单一个键的（`womfqvile`）在 1.9.5 默认的新候选搜索里按未打完处理（1–2 句 + 已打完的前缀），在旧路径（`classic`）里走桥接、仍是 3 句。
- 上游另有“同一种读音的整句最多 3 句”（1.8.3，#80）。第一页整句总数已限为 3 个，它不会先起作用。
- 长句（拼音组出来、读完整个输入、4 个字以上；学过的、手动排过的不算，见 `is_fork_long_sentence`）只在第一页：第一页多出的直接丢掉，后面的页也不再收（模型整句、双拼桥接的整句、中英混输带汉字的整句 `这UI一个…` 都算；第一页混输占的 1 个位置不变）。**两处例外**：① 窗口较窄时首页已选入但没摆下的长句，翻到第 2 页时仍放行（`allow_first_page_left`），避免永远看不到；② 辅助码模式下跳过该拦截（`allow_fork_long_sentences`，含 F1/引导键辅助码、聚拢键 `slot_aux` 以及 1.9.6 进 `lattice` 后直接辅助码居首的 `first_page.entries.front().aux_reading`），保证按辅助码筛选整句时可正常翻页。上游把多出的挪到最后，并在第 3 页开头再放 3 个，往后翻到的几乎都不对。第 2 页仍以“整句去掉最后一个词”开头，长句可以逐段上屏。不到 4 个字的整句（人名等）照上游挪到后面。
- 双拼末尾单个声母时（`vegewftimksih`）走全拼桥接，它把所有整句排在词前面，常常超过第一页给模型挑的 10 个，第一页丢掉多出的长句后就只剩 3 个。桥接因此最多给 8 个长句（`kForkBridgeLongSentences`），留 2 个位置给词，第一页仍是 3 句 + 2 个词（仅旧路径 `classic`）。
- 比输入长的词（打 `buxuyao` 出的 不需要爱情、`qrpn` 出的 全频喇叭）一个也不出：候选的字数不超过输入的音节数，双拼末尾的单个声母算一个音节（`vuq` 仍出 主权）。1.9.5 起默认的新候选搜索只在后页放这类词，由 `data/default.json` 与 `engine/include/cxxime/lattice_config.h` 的 `longer_words` 控制，两处同步改为 0（对全拼、双拼、注音、粤拼都生效）；旧路径（`classic`）里上游前 3 个留在原位、其余排到最后，补丁把 `kLeadingExtensionWords` 改为 0，`defer_extension_candidates` 把排到最后的直接丢掉。用户手动排过的词、1.9.5 的“自己的长词”（#119，用 `engine.own_word_min_syllables` 控制）不算。

## 双拼不混简拼

上游 b682349 起，双拼输入不超过 6 个键时，除了按两键一个音节读，还把每个键当声母再查一遍（自然码 `ty` 除了 ting 的字，还出 他 天 头 通用 同意，天 后面跟 ☀️）。补丁让双拼完全不按声母混查，只留一种情况：键数为奇数、前面的键全部两两成音节、最后一个键单独（只打了声母，如 `veuivgjuhbx`），这时按“各音节 + 末尾声母”读，长句末尾只打声母仍有整句。代价是双拼下不能再用声母简拼打词（`vg` 不出 中国，`zgrm` 不出 中国人民）。

- 上游 1.8.2 修了 issue #68（43636a7）：键全部成对时不再出只对应一个键的单字，但前 7 个 ting 的字后面仍插 3 个声母词（`ty` 第 2 页：同样 同意 体验）；`vg` 仍能翻到 中国，`zgrm` 仍出 中国人民。
- 上游 1.9.4 复查：`ty` 第 2 页仍是 廷 婷 同样 同意 体验，`vg` 第 2 页仍有 中国，`zgrm` 第一页仍是 增人们、祖国人民 等。补丁保留。
- 2026-12-13 用户决定保留本补丁：全拼里 `ty` 只能是简拼，双拼里两键就是一个音节，不宜放简拼。上游 1.8.2 把桥接从 `pinyin_translator.cc` 搬到 `shuangpin_bridge.cc`，补丁随之移过去，规则不变。
- 上游 1.9.5 改用新的候选搜索（`engine.candidate_order` 默认 `lattice`），双拼不再走 `shuangpin_bridge.cc`，默认仍把单键当声母查且 `lattice.initials_on_page` 在第一页强留 1–2 个声母词。上游 1.9.6 进一步在 `lattice` 里加入 `initials_apart`（整串键能读成完整双拼时不再混插单声母、同时也阻止句中单字母词导致后续音节错位），但**仍明确保留纯声母词**（`ty` 仍有 同样/同意/体验，`vg` 仍有 中国）。补丁在 `engine/src/lattice_source.cc` 给双拼关掉 `options.initials`（`&& !method.initials_kept`），末尾单键仍通过 `add_beginnings`（`kOpen`）保留，长句末尾只打声母照常出整句，1.9.6 进 `lattice` 的双拼直接辅助码（基于完整音节 `is_in_full`）也照常生效；同时在 `engine/src/engine.cc` 的“自己的长词”（#119，`own_word_request`）和英文词近期使用比对（`learned_words_recent_use`）里也对双拼关掉 `options.initials`（打满 4 个完整双拼音节仍可触发自己的长词，但 `vyur`/`bjdx` 这类两音节不再被当成 4 个声母）。字母词（`ReadAs::kLetter`）在 `spelling_rules.cc` 里单独加入，不受此限制。注：不成音节的键对（如自然码 `fk`）新路径会退回前缀按第一个键出单字（与上游一致）；`zgrm` 这类非法键对在去掉简拼后仍可能出纠错词。
- 旧路径（`engine.candidate_order` 改为 `classic` 时）仍保留 `shuangpin_bridge.cc` 的补丁：双拼自己能整个读出的字母词（小鹤 `upj` 的 U盘）照常出；上游桥接夹在句子中间的字母词（我用U盘）出不来。

## 核对候选（probe.py）

`python fork\probe.py <按键> [翻页数=4] [等模型毫秒=600]` 直接连本用户正在运行的 server（命名管道，同 TSF 的能力位），按键后打印每一页候选（`*` 是 AI 推荐），最后清掉输入：不上屏、不学习。例：`python fork\probe.py veuiyigeihjuhbxr 6`。加第 4 个参数（任意）时每键后都刷新一次，模拟真实打字；环境变量 `CTX` 可以给光标前文字。只读 server 的回应，不改任何文件。
