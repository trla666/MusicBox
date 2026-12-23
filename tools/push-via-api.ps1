# 应急推送：当 git 传输通道卡死时，改用 GitHub Git Data API 提交
# 用法: pwsh -File tools\push-via-api.ps1 -Message "提交信息"

param(
    [string]$Repo = "trla666/MusicBox",
    [string]$Branch = "main",
    [string]$Message = "chore: update",
    # 显式指定要提交的文件（相对仓库根）。不传则自动按 git diff 计算
    [string[]]$Files
)

$ErrorActionPreference = "Stop"

$env:GH_CONFIG_DIR = "D:\ProgramFiles\DevTools\gh-config"
$env:GIT_CONFIG_GLOBAL = "D:\ProgramFiles\DevTools\gitconfig"

$gh = "D:\ProgramFiles\DevTools\gh\bin\gh.exe"
$git = "D:\ProgramFiles\DevTools\git\cmd\git.exe"
$root = "D:\Projects\MusicBox"
Set-Location $root

$tmpDir = Join-Path $root ".local"
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$payloadFile = Join-Path $tmpDir "payload.json"

function Invoke-GHApi {
    param([string]$Method, [string]$Endpoint, $Payload)

    $json = $Payload | ConvertTo-Json -Depth 10 -Compress
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($payloadFile, $json, $utf8)

    if ($Method) {
        $raw = & $gh api -X $Method $Endpoint --input $payloadFile 2>&1 | Out-String
    } else {
        $raw = & $gh api $Endpoint --input $payloadFile 2>&1 | Out-String
    }

    if ($raw -match '"message"\s*:\s*"([^"]+)"' -and $raw -notmatch '"sha"') {
        throw "API 失败: $raw"
    }
    return $raw
}

# 1. 取远端当前提交
# 用 --jq 直接取字段，不把整段 JSON 拿回来再解析：
# gh 偶尔会往 stderr 打升级提示，2>&1 混进来就会把 ConvertFrom-Json 打崩。
$baseSha = (& $gh api "repos/$Repo/git/ref/heads/$Branch" --jq ".object.sha" | Out-String).Trim()
if (-not $baseSha -or $baseSha.Length -lt 7) { throw "取不到远端 HEAD（$Branch）：$baseSha" }

$baseTree = (& $gh api "repos/$Repo/git/commits/$baseSha" --jq ".tree.sha" | Out-String).Trim()
if (-not $baseTree) { throw "取不到远端 tree：$baseSha" }

Write-Output "远端基准: $($baseSha.Substring(0,7))  tree: $($baseTree.Substring(0,7))"

# 2. 计算本地相对远端的改动
if ($Files -and $Files.Count -gt 0) {
    $changed = @($Files)
    Write-Output "使用显式文件列表"
} else {
    $raw = & $git diff --name-only $baseSha HEAD 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "本地缺少远端对象 $baseSha（API 提交的提交不在本地）。请用 -Files 显式指定要提交的文件。"
    }
    $changed = $raw
}
$changed = @($changed | Where-Object { $_ -and $_.Trim() -ne "" })
Write-Output "改动文件: $($changed.Count) 个"

if ($changed.Count -eq 0) {
    Write-Output "没有需要提交的改动"
    exit 0
}

# 3. 逐个上传 blob
$entries = @()
foreach ($rel in $changed) {
    $rel = $rel.Trim().Replace('\', '/')
    $full = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $full)) {
        Write-Output "跳过（本地不存在）: $rel"
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($full)
    $b64 = [Convert]::ToBase64String($bytes)
    $resp = Invoke-GHApi "" "repos/$Repo/git/blobs" @{ content = $b64; encoding = "base64" }
    $blob = $resp | ConvertFrom-Json
    Write-Output ("  blob {0}  {1}" -f $blob.sha.Substring(0, 7), $rel)
    $entries += @{ path = $rel; mode = "100644"; type = "blob"; sha = $blob.sha }
}

# 4. 建 tree
$treeResp = Invoke-GHApi "" "repos/$Repo/git/trees" @{ base_tree = $baseTree; tree = @($entries) }
$tree = $treeResp | ConvertFrom-Json
Write-Output "新 tree: $($tree.sha.Substring(0,7))"

# 5. 建 commit
$commitBody = @{ message = $Message; tree = $tree.sha; parents = @($baseSha) }
$newCommitResp = Invoke-GHApi "" "repos/$Repo/git/commits" $commitBody
$newCommit = ($newCommitResp | ConvertFrom-Json).sha
Write-Output "新提交: $($newCommit.Substring(0,7))"

# 6. 移动分支
Invoke-GHApi "PATCH" "repos/$Repo/git/refs/heads/$Branch" @{ sha = $newCommit; force = $false } | Out-Null
Write-Output "分支 $Branch 已更新"

# 7. 本地记录远端位置（不改变工作区内容）
& $git update-ref "refs/remotes/origin/$Branch" $newCommit
Write-Output "本地 refs/remotes/origin/$Branch 已指向 $($newCommit.Substring(0,7))"
