# libledger.ps1 - the ledger of the library: what was downloaded, how the
# app switches to a model, and how a download is deleted again.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File livetest\libledger.ps1
#
# It uses the app's own functions (the same code the dialog runs) on a
# throwaway folder - the models of the user are never touched.
$ErrorActionPreference='Continue'
$app='E:\Moss\Sootglass-Studio.ps1'
$src=Get-Content -Raw $app
$a=$src.IndexOf('function Get-SgRawText')
$b=$src.IndexOf('function Show-SgModelLibraryDialog')
if($a -lt 0 -or $b -lt 0){ Write-Output 'FATAL: the library functions were not found'; exit 1 }
Invoke-Expression $src.Substring($a,$b-$a)

# the helpers the app has outside the library region - the same behaviour
function Get-AbsoluteAppPath([string]$p) {
    if(-not $p){ return '' }
    if([System.IO.Path]::IsPathRooted($p)){ return [System.IO.Path]::GetFullPath($p) }
    return [System.IO.Path]::GetFullPath((Join-Path $script:AppRoot $p))
}
function Get-RelativeAppPath([string]$p) {
    if(-not $p){ return '' }
    try {
        $root=[System.IO.Path]::GetFullPath($script:AppRoot)
        $full=[System.IO.Path]::GetFullPath($p)
        if($full.StartsWith($root,[System.StringComparison]::OrdinalIgnoreCase)){ return $full.Substring($root.Length).TrimStart('\','/') }
    } catch {}
    return $p
}
function Save-Settings { return $true }

$root='R:\TEMP\sg\ledger-test'
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $root 'models\diffusion-model') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $root 'models\vae') -Force | Out-Null
$script:AppRoot=$root
$script:Settings=@{ DiffusionModelPath=''; LlmPath=''; VaePath=''; TokenizerPath=''; T5xxlPath='' }

$fails=0
function Check([string]$Name,[bool]$Ok) {
    if($Ok){ Write-Output ("  ok   "+$Name) } else { Write-Output ("  FAIL "+$Name); $script:fails++ }
}

# a file the user brought himself - the delete must not touch it
$own=Join-Path $root 'models\moss_image_sft_int8_convrot.safetensors'
Set-Content -LiteralPath $own -Value 'my own model'

# what a download looks like
$f1=[pscustomobject]@{ Slot='diffusion-model'; File='flux-2-klein-4b-Q4_0.gguf'; Dest=(Join-Path $root 'models\diffusion-model\flux-2-klein-4b-Q4_0.gguf'); Repo='Comfy-Org/x'; Rel='split_files/diffusion_models/flux-2-klein-4b-Q4_0.gguf'; Size=2461386240; Sha256='deadbeef'; Url='https://huggingface.co/Comfy-Org/x/resolve/main/a' }
$f2=[pscustomobject]@{ Slot='vae'; File='ae.safetensors'; Dest=(Join-Path $root 'models\vae\ae.safetensors'); Repo='Comfy-Org/x'; Rel='split_files/vae/ae.safetensors'; Size=335319242; Sha256='cafe'; Url='https://huggingface.co/Comfy-Org/x/resolve/main/b' }
Set-Content -LiteralPath $f1.Dest -Value 'weights'
Set-Content -LiteralPath $f2.Dest -Value 'decoder'

Write-Output 'the ledger'
[void](Add-SgLibraryLedgerSet 'FLUX.2 Klein 4B' 'flux2.md' @($f1,$f2))
$sets=@(Get-SgLibraryInstalledSets)
Check 'the download is remembered' ($sets.Count -eq 1)
Check 'the model name is kept' ([string]$sets[0].Model -eq 'FLUX.2 Klein 4B')
Check 'both files are remembered' (@($sets[0].Files).Count -eq 2)
Check 'the size is kept' ([int64]@($sets[0].Files)[0].Size -eq 2461386240)
$again=@(Read-SgLibraryLedger)
Check 'the ledger survives a second read' ($again.Count -eq 1)

Write-Output 'the switch'
$changed=@(Set-SgLibraryModelPaths @($sets[0].Files))
Check 'the picture maker is pointed at' ($changed -contains 'DiffusionModelPath')
Check 'the decoder is pointed at' ($changed -contains 'VaePath')
Check 'the file of the download is used' ([string]$script:Settings['DiffusionModelPath'] -match 'flux-2-klein-4b-Q4_0.gguf')

Write-Output 'the delete'
$res=Remove-SgLibrarySet $sets[0]
Check 'both files are deleted' (@($res.Removed).Count -eq 2)
Check 'nothing was kept back' (@($res.Kept).Count -eq 0)
Check 'the file of the download is gone' (-not (Test-Path -LiteralPath $f1.Dest))
Check 'the second file of the download is gone' (-not (Test-Path -LiteralPath $f2.Dest))
Check 'the folder that became empty is gone' (-not (Test-Path -LiteralPath (Join-Path $root 'models\diffusion-model')))
Check 'the folder that became empty is gone (2)' (-not (Test-Path -LiteralPath (Join-Path $root 'models\vae')))
Check 'the model of the user is still there' (Test-Path -LiteralPath $own)
$cleared=@(Clear-SgLibraryPathsOf @($sets[0].Files))
Check 'the app does not point at a file that is gone' ([string]$script:Settings['DiffusionModelPath'] -eq '')

# the dialog also removes the entry from the ledger
$sets2=@(Read-SgLibraryLedger)
$rest=@($sets2 | Where-Object { [string]$_.Id -ne [string]$sets[0].Id })
if(-not $rest.Count){ [void](Save-SgLibraryLedger $rest) }
Check 'the ledger entry is gone' ((@((Read-SgLibraryLedger) | Where-Object { [string]$_.Id -eq [string]$sets[0].Id }).Count -eq 0))

Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ("RESULT: "+$(if($fails){ "$fails FAILED" } else { "all checks passed" }))
if($fails){ exit 1 } else { exit 0 }
