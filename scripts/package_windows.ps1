param(
    [string]$Version = "0.3.0",
    [string]$ReleaseDir = "build\windows\x64\runner\Release",
    [string]$OutputDir = "dist"
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$resolvedRelease = if ([System.IO.Path]::IsPathRooted($ReleaseDir)) {
    $ReleaseDir
} else {
    Join-Path $repoRoot $ReleaseDir
}
$resolvedOut = if ([System.IO.Path]::IsPathRooted($OutputDir)) {
    $OutputDir
} else {
    Join-Path $repoRoot $OutputDir
}

if (-not (Test-Path (Join-Path $resolvedRelease "batch_cia_cci_decryptor.exe"))) {
    throw "Release executable not found in $resolvedRelease. Run 'flutter build windows --release' first."
}
if (-not (Test-Path (Join-Path $resolvedRelease "decryptor_core.dll"))) {
    throw "decryptor_core.dll not found in $resolvedRelease."
}

$stageName = "Batch-CIA-CCI-Decryptor-$Version-win-x64"
$stageDir = Join-Path ([System.IO.Path]::GetTempPath()) "$stageName-$([System.Guid]::NewGuid().ToString('N').Substring(0,8))"
$zipPath = Join-Path $resolvedOut "$stageName.zip"
$shaPath = "$zipPath.sha256"

if (-not (Test-Path $resolvedOut)) { New-Item -ItemType Directory -Force -Path $resolvedOut | Out-Null }
if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
if (Test-Path $shaPath) { Remove-Item -Force $shaPath }

New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

try {
    # Copy Release runner excluding link/debug artifacts
    Get-ChildItem -Path $resolvedRelease | Where-Object {
        $_.Extension -notin @(".pdb", ".exp", ".lib")
    } | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $stageDir -Recurse -Force
    }

    # Copy license, notices, and README
    foreach ($doc in @("LICENSE", "README.md", "THIRD_PARTY_NOTICES.md")) {
        $src = Join-Path $repoRoot $doc
        if (Test-Path $src) {
            Copy-Item -Path $src -Destination $stageDir -Force
        }
    }

    Compress-Archive -Path "$stageDir\*" -DestinationPath $zipPath -CompressionLevel Optimal
    $hash = (Get-FileHash -Algorithm SHA256 -Path $zipPath).Hash.ToLowerInvariant()
    $zipFileName = [System.IO.Path]::GetFileName($zipPath)
    "$hash  $zipFileName" | Out-File -FilePath $shaPath -Encoding ascii -NoNewline
} finally {
    if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir -ErrorAction SilentlyContinue }
}

Write-Output "Packaged: $zipPath"
Write-Output "SHA-256:  $hash"
