<#
.SYNOPSIS
  Puts a signed release of Grinly where the clinics look for it.
.DESCRIPTION
  Needs two files in one folder: Grinly-x.y.z.exe and the Grinly-x.y.z.update that the owner's tool made beside it.
  It checks that the two belong together, uploads both to a release, and announces it only after that: a clinic never
  hears of a file that is not there yet. Works on Windows PowerShell 5.1, with git and gh.
.EXAMPLE
  .\tools\publish.ps1 -Installer D:\out\Grinly-1.5.0.exe -CheckOnly
  .\tools\publish.ps1 -Installer D:\out\Grinly-1.5.0.exe
#>
param(
    [Parameter(Mandatory = $true)][string]$Installer,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
$repo = 'salemsalehtech/grinly-updates'
$root = Split-Path -Parent $PSScriptRoot

function Get-Release([string]$text) {
    if (-not $text.StartsWith('GU1.')) { throw 'This is not a signed release of Grinly.' }
    $b = $text.Substring(4).Replace('-', '+').Replace('_', '/')
    $b += '=' * ((4 - $b.Length % 4) % 4)
    $all = [Convert]::FromBase64String($b)
    if ($all.Length -le 64) { throw 'The signed text is not complete.' }
    # the last 64 bytes are the signature: the owner's tool checked it, and every Grinly checks it again
    $lines = [Text.Encoding]::UTF8.GetString($all, 0, $all.Length - 64) -split "`n"
    if ($lines.Count -lt 6) { throw 'The signed text is not complete.' }
    [pscustomobject]@{ Version = $lines[0]; Day = $lines[1]; Size = [long]$lines[2]; Sha256 = $lines[3]; Address = $lines[4]
        ForAll = $lines[5] -eq 'all'; Notes = @($lines | Select-Object -Skip 6) }
}

function Get-Number([string]$version) { [version](($version.Split('.') + @('0', '0', '0'))[0..3] -join '.') }

function Invoke-Checked([string]$program) {
    & $program @args
    if ($LASTEXITCODE -ne 0) { throw "$program failed. Nothing after this step was done." }
}

$exe = Get-Item -LiteralPath $Installer
if ($exe.Name -notmatch '^Grinly-(\d+(\.\d+){1,3})\.exe$') { throw "The installer keeps the name it was built with, like Grinly-1.5.0.exe, not $($exe.Name)." }
$version = $Matches[1]
$signed = Join-Path $exe.DirectoryName "Grinly-$version.update"
if (-not (Test-Path -LiteralPath $signed)) { throw "$signed is missing. Sign the installer first." }
$text = [IO.File]::ReadAllText($signed).Trim()
$r = Get-Release $text
$address = "https://github.com/$repo/releases/download/v$version/$($exe.Name)"

if ($r.Version -ne $version) { throw "The signed text is about $($r.Version), not $version." }
if ($r.Size -ne $exe.Length) { throw 'The installer changed after it was signed: another size.' }
if ($r.Sha256 -ne (Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLower()) { throw 'The installer changed after it was signed: another SHA-256.' }
if ($r.Address -ne $address) { throw "Sign it again with this address for the download: $address" }
$latest = Join-Path $root 'latest.update'
if (Test-Path -LiteralPath $latest) {
    $now = (Get-Release ([IO.File]::ReadAllText($latest).Trim())).Version
    if ((Get-Number $version) -le (Get-Number $now)) { throw "The clinics already know $now. A new release needs a higher number." }
}

Write-Host "Grinly $version, $($r.Day), $([math]::Round($r.Size / 1MB)) MB, for $(if ($r.ForAll) { 'every clinic' } else { 'the clinics with updates' })"
if ($CheckOnly) { Write-Host 'The two files belong together. Nothing was published.'; return }

Push-Location $root
try {
    if (git status --porcelain) { throw 'This folder has changes that are not committed.' }
    Invoke-Checked git pull --ff-only
    $notes = Join-Path ([IO.Path]::GetTempPath()) "grinly-$version-notes.md"
    [IO.File]::WriteAllText($notes, ((@($r.Notes | Where-Object { $_ } | ForEach-Object { "- $_" }) + "`nSHA-256: ``$($r.Sha256)``") -join "`n"))
    Invoke-Checked gh release create "v$version" $exe.FullName $signed --repo $repo --title "Grinly $version" --notes-file $notes
    Remove-Item -LiteralPath $notes

    [IO.File]::WriteAllText($latest, $text)
    Invoke-Checked git add latest.update
    Invoke-Checked git commit --message "release: announce Grinly $version"
    Invoke-Checked git push
} finally { Pop-Location }
Write-Host 'Published. The clinics hear of it within a day.'
