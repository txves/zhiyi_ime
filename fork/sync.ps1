# [fork: runas-other-user] 上游更新后重新应用补丁：变基、自检、推送，并在 fork 的 CI 上构建安装程序。
# 用法（从任意目录运行均可；双击请用同目录的 sync.bat，它带 -Wait 运行并在结束后保留窗口）：
#   powershell -ExecutionPolicy Bypass -File fork\sync.ps1          # 同步并触发 CI 构建
#   powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -Wait    # 另外等构建完成并下载安装程序
#   powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -RunId <运行编号>  # 只下载、核验某次已有的构建
#   参数：-NoBuild 不触发构建；-Force 上游无新提交时也重新推送/构建；-Out 安装程序下载目录（默认 fork\out）
# 兼容 Windows PowerShell 5.1（文件需带 UTF-8 BOM）。脚本启动时已整体解析，变基改写本文件不影响运行。
param(
    [string]$Branch = 'runas-other-user',
    [string]$UpstreamUrl = 'https://github.com/dd1000001000/zhiyi_ime.git',
    [string]$Out = '',
    [string]$RunId = '',
    [switch]$NoBuild,
    [switch]$Wait,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'

# 运行原生命令，失败即终止（PS 5.1 不会因原生命令退出码自动抛错）
function Run([string]$exe, [string[]]$argv) {
    & $exe @argv
    if ($LASTEXITCODE -ne 0) { throw "$exe $($argv -join ' ') 失败（退出码 $LASTEXITCODE）" }
}
function Out1([string]$exe, [string[]]$argv) {
    $r = & $exe @argv
    if ($LASTEXITCODE -ne 0) { throw "$exe $($argv -join ' ') 失败（退出码 $LASTEXITCODE）" }
    return ($r | Out-String).Trim()
}
# gh 调用：网络偶发断开（EOF、TLS 超时）时最多试 6 次，间隔逐次加长
function GhRetry([string[]]$argv) {
    for ($i = 1; ; $i++) {
        $r = & gh @argv
        if ($LASTEXITCODE -eq 0) { return ($r | Out-String).Trim() }
        if ($i -ge 6) { throw "gh $($argv -join ' ') 失败（退出码 $LASTEXITCODE）" }
        Start-Sleep -Seconds (5 * $i)
    }
}

# fork 仓库（origin）的 owner/name，供 gh 使用
function Get-ForkRepo {
    $url = Out1 git @('remote', 'get-url', 'origin')
    if ($url -notmatch 'github\.com[:/](.+?/.+?)(\.git)?$') { throw "无法识别 origin：$url" }
    return $Matches[1]
}

# 等构建结束，分段并行下载安装程序产物并解压到 $Out，再按上游 verify 作业的参数核验校验和与构建来源证明
function Save-Build([string]$runId, [string]$repo) {
    # 轮询而不用 gh run watch：网络断开时 watch 会中途退出
    while ($true) {
        $info = GhRetry @('run', 'view', $runId, '-R', $repo, '--json', 'status,conclusion,headSha,headBranch,url') |
            ConvertFrom-Json
        if ($info.status -eq 'completed') { break }
        Write-Host "构建进行中（$($info.status)）：$($info.url)"
        Start-Sleep -Seconds 60
    }
    if ($info.conclusion -ne 'success') { Write-Host "构建结论：$($info.conclusion)，仍尝试下载已上传的产物。" -ForegroundColor Yellow }
    $art = (GhRetry @('api', "repos/$repo/actions/runs/$runId/artifacts") | ConvertFrom-Json).artifacts |
        Where-Object { $_.name -eq 'zhiyi-windows-release' } | Select-Object -First 1
    if (-not $art) { throw "运行 $runId 没有 zhiyi-windows-release 产物。" }

    # 产物存在 Azure Blob 上，按连接限速（实测单连接约 40 KiB/s，32 连接约 1.2 MiB/s）；gh run download
    # 只用单连接且不能续传。故切成 4 MiB 的段，最多 32 个连接并行下载；完整的段保留，中断后重新运行
    # 只补缺的段。各连接快慢悬殊（实测 30–980 KiB/s），偶有连接中途停住不动：低于 32 KiB/s 持续 15 秒
    # 就断开重连（--retry 从头重下这一段），免得一个卡住的连接拖住整轮。
    # 用系统自带的 curl/tar（Git Bash 的同名程序可能排在 PATH 前面，且其 tar 不认 C: 路径）。
    $curl = "$env:SystemRoot\System32\curl.exe"
    $parts = "$Out.parts"
    New-Item -ItemType Directory -Force $parts | Out-Null
    $seg = 4MB; $total = [int64]$art.size_in_bytes; $count = [int][math]::Ceiling($total / $seg)
    $partPath = { param($k) Join-Path $parts ('{0:D4}' -f $k) }
    $partLen = { param($k) [math]::Min([int64]$seg, $total - [int64]$k * $seg) }
    $missing = { @(0..($count - 1) | Where-Object { $f = & $partPath $_
                   -not ((Test-Path $f) -and (Get-Item $f).Length -eq (& $partLen $_)) }) }
    # 取签名下载链接（API 返回 302 的 Location，约 10 分钟过期）
    $getLink = {
        foreach ($i in 1..6) {
            $token = (& gh auth token | Out-String).Trim()
            $l = & $curl -s -o NUL -w '%{redirect_url}' --max-time 60 -H "Authorization: Bearer $token" `
                "https://api.github.com/repos/$repo/actions/artifacts/$($art.id)/zip"
            if ($l) { return $l }
            Start-Sleep -Seconds (5 * $i)
        }
        throw '取不到产物下载链接，稍后重新运行即可。'
    }
    # 等到运行中的 curl 不多于 $n 个；每分钟报告一次进度（按完成的段数：写入中的文件，
    # 目录里记录的大小不会及时更新）。用点号调用，以便更新 $shown
    $waitBelow = {
        param($n)
        while (@($procs | Where-Object { -not $_.HasExited }).Count -gt $n) {
            Start-Sleep -Seconds 1
            if (((Get-Date) - $shown).TotalSeconds -ge 60) {
                Write-Host ('已完成 {0}/{1} 段' -f ($count - (& $missing).Count), $count); $shown = Get-Date
            }
        }
    }
    $linkAt = [datetime]::MinValue; $shown = Get-Date
    for ($round = 1; $round -le 5; $round++) {
        $todo = & $missing
        if ($todo.Count -eq 0) { break }
        # 每段一个独立的 curl 进程（curl --parallel 实测并不并行）。用 Process.Start 而非 Start-Process：
        # 后者返回的对象不持有进程句柄，进程退出后再查询会“拒绝访问”。
        $procs = @()
        foreach ($k in $todo) {
            . $waitBelow 31
            # 链接用满 5 分钟就换新的；已开始的传输不受过期影响
            if ((Get-Date) - $linkAt -gt [timespan]::FromMinutes(5)) { $link = & $getLink; $linkAt = Get-Date }
            $a = [int64]$k * $seg
            $psi = New-Object Diagnostics.ProcessStartInfo $curl, `
                "-s --fail --max-time 600 --speed-limit 32768 --speed-time 15 --retry 5 --retry-delay 1 -r $a-$($a + (& $partLen $k) - 1) -o `"$(& $partPath $k)`" `"$link`""
            $psi.UseShellExecute = $false
            $procs += [Diagnostics.Process]::Start($psi)
        }
        . $waitBelow 0
        $left = (& $missing).Count
        Write-Host ('第 {0} 轮结束：已完成 {1}/{2} 段' -f $round, ($count - $left), $count)
    }
    if ((& $missing).Count -ne 0) { throw '下载未完成，重新运行即可只补缺的段。' }
    $zip = "$Out.zip"
    $stream = [IO.File]::Create($zip)
    try { foreach ($k in 0..($count - 1)) { $in = [IO.File]::OpenRead((& $partPath $k)); $in.CopyTo($stream); $in.Close() } }
    finally { $stream.Close() }
    Remove-Item -Recurse -Force $parts
    if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
    New-Item -ItemType Directory -Force $Out | Out-Null
    Run "$env:SystemRoot\System32\tar.exe" @('-xf', $zip, '-C', $Out)
    Remove-Item $zip

    # 校验和（SHA256SUMS 为 sha256sum 格式）
    foreach ($line in Get-Content (Join-Path $Out 'SHA256SUMS')) {
        if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(.+)$') { continue }
        $actual = (Get-FileHash (Join-Path $Out $Matches[2]) -Algorithm SHA256).Hash
        if ($actual -ne $Matches[1].ToUpperInvariant()) { throw "校验和不符：$($Matches[2])" }
    }
    # 构建来源证明：必须由本 fork 的 release-installer.yml、在 GitHub 托管的 runner 上、从这次运行的提交构建
    foreach ($f in Get-ChildItem $Out -File) {
        $null = GhRetry @('attestation', 'verify', $f.FullName, '--repo', $repo,
                          '--signer-workflow', "$repo/.github/workflows/release-installer.yml",
                          '--source-digest', $info.headSha, '--source-ref', "refs/heads/$($info.headBranch)",
                          '--deny-self-hosted-runners')
        Write-Host "校验和与构建来源证明核验通过：$($f.Name)"
    }
    Get-ChildItem $Out -Filter '*setup.exe' | ForEach-Object { Write-Host "安装程序：$($_.FullName)（源码提交 $($info.headSha)）" }
}

Set-Location $PSScriptRoot  # 双击或从任意目录运行时，先进入脚本所在的仓库
Set-Location (Out1 git @('rev-parse', '--show-toplevel'))
if (-not $Out) { $Out = 'fork\out' }  # fork/.gitignore 已忽略
# 解析为绝对路径：下载时用到的 .NET 文件函数不认 PowerShell 的当前目录
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
if ($RunId) { Save-Build $RunId (Get-ForkRepo); exit 0 }
$gitDir = Out1 git @('rev-parse', '--git-dir')
if ((Test-Path "$gitDir/rebase-merge") -or (Test-Path "$gitDir/rebase-apply")) {
    throw '有未完成的变基：解决冲突后 git add <文件>; git rebase --continue，完成后再运行本脚本。'
}
if (Out1 git @('status', '--porcelain', '--untracked-files=no')) { throw '工作区有未提交的改动，先提交或暂存。' }

# 1. 取上游和 fork 的最新状态；记住冲突解决方式，下次同样的冲突自动套用
if (-not ((& git remote) -contains 'upstream')) { Run git @('remote', 'add', 'upstream', $UpstreamUrl) }
Run git @('config', 'rerere.enabled', 'true')
Run git @('config', 'rerere.autoupdate', 'true')
Run git @('fetch', 'upstream')
Run git @('fetch', 'origin')

$remoteBranch = "origin/$Branch"
& git merge-base --is-ancestor upstream/main $remoteBranch
$based = $LASTEXITCODE -eq 0
# 本地分支有没推送的提交（新补丁）时也要推送、构建
$pushed = (& git rev-parse $Branch) -eq (& git rev-parse $remoteBranch)
if ($based -and $pushed -and -not $Force) {
    Write-Host "$remoteBranch 已基于最新的 upstream/main，无需同步（-Force 可强制重新构建；如已有构建正在进行或已完成，可用 -RunId <运行编号> 下载核验）。"
    exit 0
}

# 2. 上游这次改动里与跨用户隔离相关的文件：自检只覆盖互斥体，这些需要人工看一眼
$oldBase = Out1 git @('merge-base', $remoteBranch, 'upstream/main')
$pattern = 'CreateMutexW|OpenMutexW|Local\\\\|Global\\\\|make_user_pipe_name|GetUserNameW|PIPE_SDDL|' +
           'FILE_FLAG_FIRST_PIPE_INSTANCE|GetNamedPipe(Client|Server)|ImpersonateNamedPipeClient|' +
           'TokenUser|EqualSid|kServerInstanceMutex|start_server_on_demand'
$touched = & git diff --name-only "$oldBase" upstream/main "-G$pattern" -- ipc server tsf shared settings
if ($touched) {
    Write-Host '注意：上游改动涉及管道/互斥体/用户身份相关代码，建议核对是否影响跨用户使用：' -ForegroundColor Yellow
    $touched | ForEach-Object { Write-Host "  $_" }
}

# 3. 把补丁提交变基到上游最新（本地分支落后于 fork 时先快进，免得推送覆盖别处的提交）
Run git @('switch', $Branch)
& git merge-base --is-ancestor $Branch $remoteBranch
if ($LASTEXITCODE -eq 0) { Run git @('merge', '--ff-only', $remoteBranch) }
$env:GIT_EDITOR = 'true'  # rebase --continue 不打开编辑器（只影响本脚本进程）
& git rebase upstream/main
$rc = $LASTEXITCODE  # 单独保存：条件里的 git diff 会改写 $LASTEXITCODE
# 冲突与以前解决过的完全相同时 rerere 已自动解决并暂存，直接继续；还有未解决的冲突才交给人工
while ($rc -ne 0 -and (Test-Path "$gitDir/rebase-merge") -and -not (& git diff --name-only --diff-filter=U)) {
    Write-Host '冲突已按上次的解决方式自动处理（rerere），继续变基。' -ForegroundColor Yellow
    & git rebase --continue
    $rc = $LASTEXITCODE
}
if ($rc -ne 0) {
    Write-Host '变基有冲突。冲突的文件属于哪个补丁、怎么取舍，见 fork\doc\patches.md 的「变基冲突时」。然后：' -ForegroundColor Red
    Write-Host '  git add <文件>; git rebase --continue    （放弃：git rebase --abort）'
    Write-Host '完成后重新运行本脚本。'
    exit 1
}

# 4. 自检：补丁仍在、上游没有绕开常量另写会话级名字、模拟跨用户的运行测试通过
$header = Get-Content -Raw -Encoding UTF8 'shared/include/cxxime/server_launcher.h'
if ($header -notmatch 'inline constexpr ServerInstanceMutexName kServerInstanceMutex') {
    throw 'server_launcher.h 里找不到补丁的 kServerInstanceMutex 定义。'
}
# PS 5.1 传给原生命令的参数里含双引号会被拆坏，故 git grep 只搜不含引号的部分，再在本地筛出 ...Server" 字面量
$bypass = & git grep -n -F 'ZhiyiIME.Server' -- '*.cc' '*.cpp' '*.h' ':!shared/include/cxxime/server_launcher.h' ':!fork/' |
    Where-Object { $_ -match 'ZhiyiIME\.Server"' }
if ($bypass) {
    $bypass | ForEach-Object { Write-Host "  $_" }
    throw '上游在别处直接写了会话级互斥体名，需改为使用 kServerInstanceMutex。'
}
# 其余补丁只提示：上游采纳或改写了同样的功能时，找不到是正常的
if (-not (& git grep -l -F 'immersive_light_highlight' -- ui/src/candidate_window.cc)) {
    Write-Host '提示：ui/src/candidate_window.cc 里没有选中项配色补丁，候选框的选中项会是上游的样子。' -ForegroundColor Yellow
}
# 用 . 代替引号：PS 5.1 传给原生命令的参数里含双引号会被拆坏
if (-not (& git grep -l -E 'shown_sentences.: 3,' -- data/default.json) -or
    -not (& git grep -l -E 'long_input_syllables.: 0,' -- data/default.json)) {
    Write-Host '提示：data/default.json 里没有「整句最多 3 个」（shown_sentences 3、long_input_syllables 0），第一页的整句个数会照上游。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'if (!is_fork_long_sentence(entry, input.size())) extra.push_back' -- engine/src/engine.cc)) {
    Write-Host '提示：engine/src/engine.cc 的 move_extra_sentences_back 里没有「多出的长句丢掉」，它们会排到后面的页。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'kLeadingExtensionWords = 0' -- engine/src/candidate_tiers.h)) {
    Write-Host '提示：engine/src/candidate_tiers.h 的 kLeadingExtensionWords 不是 0，比输入长的词会留下前几个。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'continue;  // [fork: runas-other-user]' -- engine/src/pinyin_translator.cc)) {
    Write-Host '提示：engine/src/pinyin_translator.cc 的 defer_extension_candidates 里没有「比输入长的词丢掉」，qrpn 会翻出 全频喇叭。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'first_page_left_.count(paging_identity(entry)) == 0' -- engine/src/later_pages.cc) -or
    -not (& git grep -l -F 'admission.allow_first_page_left(first_page.entries, shown);' -- engine/src/engine.cc) -or
    -not (& git grep -l -F 'admission.allow_fork_long_sentences();' -- engine/src/engine.cc) -or
    -not (& git grep -l -F 'first_page.entries.front().aux_reading' -- engine/src/engine.cc)) {
    Write-Host '提示：later_pages.cc / engine.cc 的「长句只在第一页（保留首页未显示完与辅助码翻页）」补丁不完整。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'kForkBridgeLongSentences' -- engine/src/shuangpin_bridge.cc)) {
    Write-Host '提示：engine/src/shuangpin_bridge.cc 里没有「桥接长句最多 8 个」补丁，双拼末尾单个声母时第一页会只剩 3 个长句。' -ForegroundColor Yellow
}
if (-not (& git grep -l -F 'if (!trailing_initial) return readings;' -- engine/src/shuangpin_bridge.cc)) {
    Write-Host '提示：engine/src/shuangpin_bridge.cc 里没有「双拼不混简拼」补丁，自然码 ty 第 2 页会有 同样 同意 体验。' -ForegroundColor Yellow
}
# 1.9.5 起全拼、双拼默认走新的候选搜索（engine.candidate_order = lattice），上面几项只管旧路径（classic），这里查新路径
if (-not (& git grep -l -F 'options.initials = policy.abbreviations && !method.initials_kept;' -- engine/src/lattice_source.cc) -or
    -not (& git grep -l -F 'options.initials = policy.abbreviations && !pinyin_method().initials_kept;' -- engine/src/engine.cc)) {
    Write-Host '提示：lattice_source.cc / engine.cc 里没有完整的「双拼不混简拼」补丁（新候选搜索及自己的长词 #119）。' -ForegroundColor Yellow
}
if (-not (& git grep -l -E 'longer_words.: 0,' -- data/default.json) -or
    -not (& git grep -l -F 'int longer_words = 0;' -- engine/include/cxxime/lattice_config.h)) {
    Write-Host '提示：data/default.json 或 lattice_config.h 的 longer_words 不是 0，新的候选搜索后面的页会有比输入长的词。' -ForegroundColor Yellow
}
$gxx = Get-Command g++ -ErrorAction SilentlyContinue
if ($gxx) {
    $exe = Join-Path $env:TEMP 'zhiyi_verify_runas_patch.exe'
    Run $gxx.Source @('-std=c++17', '-DUNICODE', '-D_UNICODE', '-Ishared/include',
                      'fork/verify_runas_patch.cc', '-ladvapi32', '-o', $exe)
    try { Run $exe @() } finally { Remove-Item $exe -ErrorAction SilentlyContinue }
} else {
    Write-Host '未找到 g++，跳过本地运行自检（CI 构建仍会编译全部代码）。' -ForegroundColor Yellow
}

# 5. 推送补丁分支（只覆盖本脚本上次推送的状态）
Run git @('push', '--force-with-lease', 'origin', $Branch)
# 补齐构建依赖的备份（上游换了模型等依赖时只下载、上传新的，删掉旧的），上游消失后仍能构建，见 mirror_deps.ps1。
# 失败不影响本次构建，下次同步时会再补
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'mirror_deps.ps1')
if ($LASTEXITCODE -ne 0) {
    Write-Host '依赖备份未完成（不影响本次构建），可稍后单独运行 fork\mirror_deps.ps1 补齐。' -ForegroundColor Yellow
}
if ($NoBuild) { exit 0 }

# 6. 在 fork 的 CI 上构建安装程序（上游 release-installer.yml 的手动运行：只构建，不发布）
$repo = Get-ForkRepo
# 新 fork 的工作流默认停用，须先在 Actions 页面手动启用一次（GitHub 没有对应的公开 API）
$workflows = GhRetry @('api', "repos/$repo/actions/workflows", '--jq', '.workflows[].path')
if ($workflows -notmatch 'release-installer\.yml') {
    Write-Host "fork 的工作流尚未启用：打开 https://github.com/$repo/actions 点击启用，然后运行：" -ForegroundColor Yellow
    Write-Host '  powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -Force'
    exit 1
}
$since = (Get-Date).ToUniversalTime()
$null = GhRetry @('workflow', 'run', 'release-installer.yml', '--ref', $Branch, '-R', $repo)
$run = $null
for ($i = 0; $i -lt 30 -and -not $run; $i++) {
    Start-Sleep -Seconds 2
    $runs = GhRetry @('run', 'list', '-R', $repo, '--workflow', 'release-installer.yml', '--branch', $Branch,
                      '-L', '5', '--json', 'databaseId,url,createdAt') | ConvertFrom-Json
    $run = $runs | Where-Object { ([datetime]$_.createdAt).ToUniversalTime() -ge $since.AddSeconds(-5) } |
        Select-Object -First 1
}
if (-not $run) { throw '已触发构建，但未找到对应的运行记录，请到 GitHub Actions 页面查看。' }
Write-Host "构建已开始：$($run.url)"
if (-not $Wait) {
    Write-Host "构建完成后下载并核验：powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -RunId $($run.databaseId)"
    exit 0
}
Save-Build $run.databaseId $repo
