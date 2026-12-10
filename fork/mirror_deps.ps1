# [fork: runas-other-user] 备份构建依赖，上游仓库、上游的模型仓库消失后仍能构建。
# 备份对象是 scripts/deps.lock.json 钉住的全部文件：上游训练的推荐模型（抱抱脸 zhiyi-ime）、n-gram、
# 语言包、VAD，以及 ONNX Runtime、WebView2 SDK、NSIS。按 SHA-256 命名，存两份：
#   本机 fork\mirror\<sha256>（git 已忽略）；fork 的 Release “deps-mirror” 的附件 <sha256>。
# 两处都只留当前锁文件的版本：上游换掉的旧模型、旧工具链会被删除，不会越积越多。
# 上游的 scripts/fetch_deps.py 本来就先按 SHA-256 查下载缓存（tools-cache/downloads），命中就不联网，
# 所以只要把这些文件放进缓存，CI 就不再需要上游的下载地址。
# 用法（sync.ps1 每次同步后会自动运行第一种）：
#   powershell -ExecutionPolicy Bypass -File fork\mirror_deps.ps1             # 补齐备份，只下载、上传缺的
#   powershell -ExecutionPolicy Bypass -File fork\mirror_deps.ps1 -UseMirror  # 上游消失后：让 CI 先从镜像取依赖
# 兼容 Windows PowerShell 5.1（文件需带 UTF-8 BOM）。
param(
    [switch]$UseMirror,
    [string]$Tag = 'deps-mirror'
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
Set-Location ((& git rev-parse --show-toplevel | Out-String).Trim())
$url = (& git remote get-url origin | Out-String).Trim()
if ($url -notmatch 'github\.com[:/](.+?/.+?)(\.git)?$') { throw "无法识别 origin：$url" }
$repo = $Matches[1]
# 用绝对路径：[IO.File] 按进程的当前目录解析相对路径，不跟随 Set-Location
$workflow = Join-Path (Get-Location) '.github/workflows/release-installer.yml'

if ($UseMirror) {
    # 在“恢复下载缓存”之前插入一步：把镜像的全部附件下载到缓存目录。只在上游消失后使用：那时上游不再
    # 更新，改工作流不会再有冲突。
    $text = [IO.File]::ReadAllText($workflow)
    if ($text.Contains("release download $Tag")) { Write-Host '工作流已在使用镜像。'; exit 0 }
    $anchor = "      - name: Restore downloads`n"
    # （PowerShell 把中文弯引号也当作字符串引号，故提示里用直角引号）
    if (-not $text.Contains($anchor)) { throw "$workflow 里找不到「Restore downloads」这一步，请手动添加。" }
    $step = "      # [fork: runas-other-user] 上游的下载地址已失效：依赖改从 fork 的镜像取（fork/mirror_deps.ps1）`n" +
            "      - name: Dependencies from the fork's mirror`n" +
            "        shell: pwsh`n" +
            "        env:`n" +
            "          GH_TOKEN: `${{ github.token }}`n" +
            "        run: gh release download $Tag -R `$env:GITHUB_REPOSITORY -D tools-cache/downloads --skip-existing`n`n"
    [IO.File]::WriteAllText($workflow, $text.Replace($anchor, $step + $anchor))
    & git add $workflow
    & git commit -m "[fork: runas-other-user] 上游已不可用：构建依赖改从 fork 的镜像 $Tag 取"
    if ($LASTEXITCODE -ne 0) { throw 'git commit 失败' }
    Write-Host '已提交。推送并构建：git push origin HEAD，然后运行 fork\sync.bat 或 gh workflow run release-installer.yml'
    exit 0
}

# 锁文件里的每个文件：下载地址和 SHA-256（url_base 的条目每个文件一个地址）
$lock = Get-Content -Raw -Encoding UTF8 'scripts/deps.lock.json' | ConvertFrom-Json
$pins = foreach ($it in $lock.items) {
    if ($it.url_base) { foreach ($f in $it.files) { [pscustomobject]@{ item = $it.name; url = $it.url_base + $f.name; sha = $f.sha256 } } }
    else { [pscustomobject]@{ item = $it.name; url = $it.url; sha = $it.sha256 } }
}
# 锁文件格式变了时读不出条目，后面的“删除旧版本”会把备份删光：先停下
if (@($pins).Count -eq 0 -or @($pins | Where-Object { $_.sha -notmatch '^[0-9a-f]{64}$' -or -not $_.url })) {
    throw 'scripts/deps.lock.json 的格式与本脚本不符，未下载、未删除任何文件，需要更新本脚本。'
}

# 1. 本机备份：已有且哈希正确的跳过；新下载的先校验再改名
$dir = Join-Path (Get-Location) 'fork\mirror'
New-Item -ItemType Directory -Force $dir | Out-Null
$curl = "$env:SystemRoot\System32\curl.exe"
foreach ($p in $pins) {
    $file = Join-Path $dir $p.sha
    if ((Test-Path $file) -and (Get-FileHash $file -Algorithm SHA256).Hash -eq $p.sha.ToUpperInvariant()) { continue }
    Write-Host "下载 $($p.item)：$($p.url)"
    # 抱抱脸经代理时偶尔中途断开：-C - 让每次重试从已下载处续传，一分钟低于 2 KiB/s 视为卡住、重试
    & $curl -sSL --fail --retry 10 --retry-all-errors --retry-delay 3 -C - --speed-limit 2048 --speed-time 60 `
        --max-time 1800 -o "$file.part" $p.url
    if ($LASTEXITCODE -ne 0) { throw "下载失败：$($p.url)" }
    if ((Get-FileHash "$file.part" -Algorithm SHA256).Hash -ne $p.sha.ToUpperInvariant()) {
        Remove-Item "$file.part"; throw "哈希不符：$($p.url)"
    }
    Move-Item -Force "$file.part" $file
}
# 删除不在当前锁文件里的旧版本（连同下载到一半的 .part）
$keep = @($pins | ForEach-Object { $_.sha }) + 'index.tsv'
Get-ChildItem $dir -File | Where-Object { $keep -notcontains ($_.Name -replace '\.part$', '') } |
    ForEach-Object { Write-Host "删除旧版本：$($_.Name)"; Remove-Item $_.FullName }
# 对照表：哪个哈希是哪个文件
$index = Join-Path $dir 'index.tsv'
[IO.File]::WriteAllLines($index, [string[]]($pins | ForEach-Object { "$($_.sha)`t$($_.item)`t$($_.url)" } | Sort-Object -Unique))

# 2. fork 的 Release：没有就建（标为非最新版，不触发任何工作流），只上传缺的附件。
# PowerShell 5.1 在 Stop 模式下会把外部命令写到错误输出的文字当成致命错误，这里改为只看退出码
$ErrorActionPreference = 'Continue'
# 先确认 Release 是否存在：网络偶发断开时重试，只有 gh 明确答「不存在」才去创建
$exists = $false
for ($try = 1; $try -le 3; $try++) {
    $msg = & gh release view $Tag -R $repo --json tagName 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { $exists = $true; break }
    if ($msg -match 'release not found') { break }
}
if (-not $exists) {
    if ($msg -notmatch 'release not found') { throw "读取 Release 失败，请重新运行：$msg" }
    & gh release create $Tag -R $repo --latest=false --title 'Build dependencies mirror' `
        --notes 'fork/mirror_deps.ps1: the files of scripts/deps.lock.json, named by SHA-256 (index.tsv lists them). Licenses: THIRD_PARTY_NOTICES.txt.'
    if ($LASTEXITCODE -ne 0) { throw '创建 Release 失败' }
}
# 上传一个附件。经代理偶尔中途断开：最多试 3 次，--clobber 覆盖上次留下的半截附件
function Send-Asset($file) {
    for ($try = 1; $try -le 3; $try++) {
        & gh release upload $Tag $file -R $repo --clobber
        if ($LASTEXITCODE -eq 0) { return }
    }
    throw "上传失败：$file"
}
for ($try = 1; $try -le 3; $try++) {   # 读附件列表同样可能中途断开
    $have = @(& gh release view $Tag -R $repo --json assets --jq '.assets[].name')
    if ($LASTEXITCODE -eq 0) { break }
}
if ($LASTEXITCODE -ne 0) { throw '读取 Release 附件列表失败，请重新运行' }
foreach ($p in ($pins | Sort-Object sha -Unique)) {
    if ($have -contains $p.sha) { continue }
    Write-Host "上传 $($p.item)（$($p.sha.Substring(0, 12))…）"
    Send-Asset (Join-Path $dir $p.sha)
}
Send-Asset $index
# Release 上也删掉旧版本：-UseMirror 时 CI 会下载全部附件。删除失败不影响构建，下次再删
foreach ($name in $have) {
    if ($keep -contains $name) { continue }
    Write-Host "删除 Release 上的旧版本：$name"
    & gh release delete-asset $Tag $name -R $repo -y
    if ($LASTEXITCODE -ne 0) { Write-Host "删除失败，下次运行时再删：$name" -ForegroundColor Yellow }
}
Write-Host "依赖镜像已齐全：本机 $dir；https://github.com/$repo/releases/tag/$Tag"
