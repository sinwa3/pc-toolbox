# 끄기 타이머 배포: release 빌드 → 라이브러리 고지문 생성 → GitHub 릴리즈에 올리기.
# 사용: powershell -NoProfile -ExecutionPolicy Bypass -File release.ps1 -Version 0.1.1 [-NoticesOnly] [-NotesOnly]
#   -Version     Cargo.toml의 version과 같아야 한다. 태그는 off-timer-v<버전>.
#   -NotesOnly   빌드·업로드 없이 이미 있는 릴리즈의 제목과 글만 CHANGELOG.md에 맞춰 고친다.
# 릴리즈 제목과 글은 CHANGELOG.md의 그 버전 부분을 쓰고, 받는 파일 표(SHA256)와 비교 링크를 덧붙인다.
#   -NoticesOnly 빌드·업로드 없이 고지문만 만든다(확인용).
# 같은 태그의 릴리즈가 이미 있으면 파일을 덮어쓰고 글도 맞춘다.
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [switch]$NoticesOnly,
    [switch]$NotesOnly
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = "sinwa3/pc-toolbox"
$tag = "off-timer-v$Version"
$env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"

foreach ($cmd in "cargo", "cargo-about", "gh") {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "$cmd 을(를) 찾을 수 없어요." }
}

# CHANGELOG.md에서 이 버전의 제목과 글을 읽는다.
$lines = [IO.File]::ReadAllLines((Join-Path $here "CHANGELOG.md"))
$versions = @()
$summary = ""
$section = @()
$current = ""
foreach ($line in $lines) {
    if ($line -match '^## (\d+\.\d+\.\d+) \S (.+) \(\d{4}-\d{2}-\d{2}\)$') {
        $current = $Matches[1]
        $versions += $current
        if ($current -eq $Version) { $summary = $Matches[2] }
    } elseif ($current -eq $Version) { $section += $line }
}
if (-not $summary) { throw "CHANGELOG.md에 $Version 부분이 없어요. 먼저 적어 주세요." }
$title = "끄기 타이머 $Version – $summary"
$index = [array]::IndexOf($versions, $Version)
$previous = if ($index + 1 -lt $versions.Count) { $versions[$index + 1] } else { "" }

function New-NotesFile([string]$Sha256) {
    $text = ($section -join "`n").Trim() + "`n`n### 받기`n`n| 파일 | 종류 | SHA256 |`n| --- | --- | --- |`n"
    $text += "| ``off-timer.exe`` | 무설치 버전 | ``$Sha256`` |`n`n"
    $text += "Windows 10·11 64비트용. 이 파일 하나만 받으면 됨. 처음 실행할 때 `"Windows의 PC 보호`" 창이 뜨면 **추가 정보 → 실행** 선택.`n"
    $text += "``THIRD-PARTY-LICENSES.txt``는 함께 들어간 오픈소스 라이브러리와 글꼴의 라이선스.`n"
    if ($previous) { $text += "`n**전체 변경 내역**: https://github.com/$repo/compare/off-timer-v$previous...$tag`n" }
    $file = Join-Path $here "target\release\release-notes.md"
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    [IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding $false))
    return $file
}

if ($NotesOnly) {
    # 올라가 있는 exe의 해시를 그대로 쓴다(다시 빌드하면 해시가 달라진다).
    $digest = gh release view $tag --repo $repo --json assets --jq '.assets[] | select(.name == \"off-timer.exe\") | .digest'
    if ($LASTEXITCODE -ne 0 -or $digest -notmatch '^sha256:([0-9a-f]{64})$') { throw "$tag 의 off-timer.exe 해시를 못 읽었어요." }
    $notes = New-NotesFile $Matches[1]
    gh release edit $tag --repo $repo --title $title --notes-file $notes
    if ($LASTEXITCODE -ne 0) { throw "릴리즈 글을 고치지 못했어요." }
    return
}

$toml = Get-Content (Join-Path $here "Cargo.toml") -Raw
if ($toml -notmatch '(?m)^version\s*=\s*"([^"]+)"') { throw "Cargo.toml에서 version을 못 찾았어요." }
if ($Matches[1] -ne $Version) { throw "Cargo.toml version($($Matches[1]))과 -Version($Version)이 달라요. 먼저 맞춰 주세요." }

Push-Location $here
try {
    $out = Join-Path $here "target\release"
    $notices = Join-Path $out "THIRD-PARTY-LICENSES.txt"
    $exe = Join-Path $out "off-timer.exe"

    if (-not $NoticesOnly) {
        Write-Host "1/3 release 빌드..."
        cargo build --release
        if ($LASTEXITCODE -ne 0) { throw "빌드에 실패했어요." }
    }

    Write-Host "2/3 라이브러리 고지문 생성..."
    New-Item -ItemType Directory -Force $out | Out-Null
    cargo about generate about.hbs -o $notices
    if ($LASTEXITCODE -ne 0) { throw "고지문 생성에 실패했어요. about.toml의 accepted에 없는 라이선스가 있는지 확인해 주세요." }
    Write-Host ("   {0} ({1:N0} KB)" -f $notices, ((Get-Item $notices).Length / 1KB))
    if ($NoticesOnly) { return }

    Write-Host "3/3 GitHub 릴리즈 $tag ..."
    # 릴리즈가 없으면 gh가 stderr에 쓰는데, 5.1은 Stop 상태에서 이를 오류로 멈추므로 잠시 풀어 둔다.
    $ErrorActionPreference = "Continue"
    gh release view $tag --repo $repo *> $null
    $exists = $LASTEXITCODE -eq 0
    $ErrorActionPreference = "Stop"
    $notes = New-NotesFile (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
    if ($exists) {
        gh release upload $tag $exe $notices --repo $repo --clobber
        if ($LASTEXITCODE -eq 0) { gh release edit $tag --repo $repo --title $title --notes-file $notes }
    } else {
        gh release create $tag $exe $notices --repo $repo --target main --title $title --notes-file $notes
    }
    if ($LASTEXITCODE -ne 0) { throw "릴리즈 올리기에 실패했어요." }
    Write-Host "완료: https://github.com/$repo/releases/tag/$tag"
} finally {
    Pop-Location
}
