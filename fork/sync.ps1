# [fork: runas-other-user] 上游更新后重新应用补丁：变基、自检、推送，并在 fork 的 CI 上构建安装程序。
# 用法（仓库任意目录）：
#   powershell -ExecutionPolicy Bypass -File fork\sync.ps1          # 同步并触发 CI 构建
#   powershell -ExecutionPolicy Bypass -File fork\sync.ps1 -Wait    # 另外等构建完成并下载安装程序
#   参数：-NoBuild 不触发构建；-Force 上游无新提交时也重新推送/构建；-Out 安装程序下载目录
# 兼容 Windows PowerShell 5.1（文件需带 UTF-8 BOM）。脚本启动时已整体解析，变基改写本文件不影响运行。
param(
    [string]$Branch = 'runas-other-user',
    [string]$UpstreamUrl = 'https://github.com/dd1000001000/zhiyi_ime.git',
    [string]$Out = '',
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
# gh 调用：网络偶发断开（EOF、TLS 超时）时重试 3 次
function GhRetry([string[]]$argv) {
    for ($i = 1; ; $i++) {
        $r = & gh @argv
        if ($LASTEXITCODE -eq 0) { return ($r | Out-String).Trim() }
        if ($i -ge 3) { throw "gh $($argv -join ' ') 失败（退出码 $LASTEXITCODE）" }
        Start-Sleep -Seconds 5
    }
}

Set-Location (Out1 git @('rev-parse', '--show-toplevel'))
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
if ($LASTEXITCODE -eq 0 -and -not $Force) {
    Write-Host "$remoteBranch 已基于最新的 upstream/main，无需同步（-Force 可强制重新构建）。"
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
    Write-Host '变基有冲突。补丁只改 shared/include/cxxime/server_launcher.h 一处：保留上游的新改动，' -ForegroundColor Red
    Write-Host '再把 kServerInstanceMutex 的定义换成补丁里的 ServerInstanceMutexName 版本。然后：' -ForegroundColor Red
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
if ($NoBuild) { exit 0 }

# 6. 在 fork 的 CI 上构建安装程序（上游 release-installer.yml 的手动运行：只构建，不发布）
# fork 仓库（origin）的 owner/name，供 gh 使用
$originUrl = Out1 git @('remote', 'get-url', 'origin')
if ($originUrl -notmatch 'github\.com[:/](.+?/.+?)(\.git)?$') { throw "无法识别 origin：$originUrl" }
$repo = $Matches[1]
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
    Write-Host "构建完成后下载：gh run download $($run.databaseId) -R $repo -n zhiyi-windows-release -D <目录>"
    exit 0
}
& gh run watch $run.databaseId -R $repo --exit-status --interval 60
if ($LASTEXITCODE -ne 0) {
    # 构建之后的证明/校验作业可能因 fork 权限失败，只要安装程序产物已上传就继续下载
    Write-Host '工作流未全部成功，尝试下载已上传的安装程序……' -ForegroundColor Yellow
}
if (-not $Out) { $Out = Join-Path (Get-Location) 'fork/out' }  # fork/.gitignore 已忽略
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
$null = GhRetry @('run', 'download', $run.databaseId, '-R', $repo, '-n', 'zhiyi-windows-release', '-D', $Out)
Get-ChildItem $Out -Filter '*setup.exe' | ForEach-Object { Write-Host "安装程序：$($_.FullName)" }
