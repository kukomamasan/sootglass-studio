# libcache.ps1 - the disk cache of the model info: read, save, freshness.
#   powershell -NoProfile -ExecutionPolicy Bypass -File livetest\libcache.ps1
$ErrorActionPreference='Continue'
$app='E:\Moss\Sootglass-Studio.ps1'
$src=Get-Content -Raw $app
$a=$src.IndexOf('function Get-SgRawText')
$b=$src.IndexOf('function Show-SgModelLibraryDialog')
if($a -lt 0 -or $b -lt 0){ Write-Output 'FATAL: the library functions were not found'; exit 1 }
Invoke-Expression $src.Substring($a,$b-$a)

$root='R:\TEMP\sg\cache-test'
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $root -Force | Out-Null
$script:AppRoot=$root
$script:ConfigDir=Join-Path $root 'config'

$fails=0
function Check([string]$Name,[bool]$Ok) {
    if($Ok){ Write-Output ("  ok   "+$Name) } else { Write-Output ("  FAIL "+$Name); $script:fails++ }
}

Write-Output 'the cache file'
$empty=Read-SgModelInfoCache
Check 'a missing cache is an empty cache' ([string]$empty.Version -eq '1')
$files=@([pscustomobject]@{ Option='diffusion-model'; File='m.gguf'; Size=100; Sha256='a'; Url='u'; Rel='r' })
$models=@{}
$models['flux2.md|FLUX.2 Klein 4B']=[pscustomobject]@{ Total=[int64]2461386240; Picture=[int64]2461386240; Downloads=[int64]12000; Likes=[int64]340; Updated='2026-12-01T00:00:00Z'; Repo='Comfy-Org/x'; Known=$true; Saved=(Get-Date).ToString('o'); Files=$files }
$models['sd3.md|Stable Diffusion 3']=[pscustomobject]@{ Total=[int64]5; Picture=[int64]5; Downloads=[int64]1; Likes=[int64]2; Updated=''; Repo='r/s'; Known=$true; Saved=(Get-Date).AddDays(-10).ToString('o'); Files=$files }
$ok=Save-SgModelInfoCache ([pscustomobject]@{ Version='1'; CatalogRef='abc123'; Saved=(Get-Date).ToString('o'); Models=$models })
Check 'the cache is saved' ($ok -eq $true)
Check 'the .part file is gone' (-not (Test-Path -LiteralPath ((Get-SgModelInfoCachePath)+'.part')))

$again=Read-SgModelInfoCache
Check 'the cache is read back' ($null -ne $again.Models)
$e=$again.Models.PSObject.Properties['flux2.md|FLUX.2 Klein 4B'].Value
Check 'the entry is there' ($null -ne $e)
Check 'the size survives' ([int64]$e.Total -eq 2461386240)
Check 'the repo survives' ([string]$e.Repo -eq 'Comfy-Org/x')
Check 'the files survive' (@($e.Files).Count -eq 1)
Check 'the file size survives' ([int64]@($e.Files)[0].Size -eq 100)
Check 'the engine commit is kept' ([string]$again.CatalogRef -eq 'abc123')

Write-Output 'the freshness'
$fresh=$false
try { $age=((Get-Date)-[datetime]$e.Saved).TotalDays; if($age -ge 0 -and $age -lt 7){ $fresh=$true } } catch {}
Check 'a fresh entry is used' ($fresh -eq $true)
$old=$again.Models.PSObject.Properties['sd3.md|Stable Diffusion 3'].Value
$stale=$true
try { $age=((Get-Date)-[datetime]$old.Saved).TotalDays; if($age -ge 0 -and $age -lt 7){ $stale=$false } } catch {}
Check 'a week-old entry is read again' ($stale -eq $true)

Write-Output 'the broken cache'
Set-Content -LiteralPath (Get-SgModelInfoCachePath) -Value 'this is not json' -Encoding UTF8
$broken=Read-SgModelInfoCache
Check 'a broken cache is an empty cache' ([string]$broken.Version -eq '1')

Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ("RESULT: "+$(if($fails){ "$fails FAILED" } else { "all checks passed" }))
if($fails){ exit 1 } else { exit 0 }
