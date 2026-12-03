# Sootglass Studio - portable hardware setup foundation
# Windows PowerShell 5.1 | All paths are resolved relative to this script.
[CmdletBinding()]
param([switch]$SetupOnly,[switch]$ReturnToGenerator,[switch]$SgHiddenConsole)

$ErrorActionPreference = 'Stop'
$script:AppRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
# v0.3.52 (audit HIGH): Quote-ProcessArgument is used by the FIRST-SCREEN
# self-relaunch below and by the setup/rescan relaunches at the very end of
# the file. It used to be DEFINED at line ~2800, after that first use - at
# run time the call threw CommandNotFoundException, the catch{} swallowed it
# and the relaunch silently never ran. Functions must exist before their
# first EXECUTION in a top-down script, so the definition lives at the very top.
# v0.3.53: run nvidia-smi (or any small CLI probe) on the UI thread with a
# HARD kill-timeout - the plain '& tool' form waited forever for a hung
# driver and froze the window. Returns @{ Text; ExitCode } (ExitCode $null
# on timeout/failure).
function Start-SgSmiCapture([string]$ToolPath,[string]$Arguments,[int]$TimeoutMs=4000) {
    $r = @{ Text = ''; ExitCode = $null }
    try {
        $psi=New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName=$ToolPath; $psi.Arguments=$Arguments
        $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
        $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
        $proc=New-Object System.Diagnostics.Process
        $proc.StartInfo=$psi
        if($proc.Start()){
            $outTask=$proc.StandardOutput.ReadToEndAsync()
            $errTask=$proc.StandardError.ReadToEndAsync()
            if($proc.WaitForExit($TimeoutMs)){
                $r.Text=([string]$outTask.Result+"`n"+[string]$errTask.Result)
                try { $r.ExitCode=$proc.ExitCode } catch {}
            } else { try { $proc.Kill() } catch {} }
        }
    } catch {}
    try { $proc.Dispose() } catch {}
    return $r
}

# v0.3.53 leak sweep: a ToolTip component is NOT disposed when its form is
# (it is not in the form's components container) - one native handle leaked
# per dialog open. Hooking the Disposed event of any control in the dialog
# tree disposes the tooltip when the dialog closes.
function Add-SgTipDispose([object]$Tip,[object]$OnControl) {
    try { if ($Tip -and $OnControl) { $OnControl.add_Disposed({ try { $Tip.Dispose() } catch {} }.GetNewClosure()) } } catch {}
}

function Quote-ProcessArgument([string]$value) {
    if ($null -eq $value) { return '""' }
    return '"' + ($value -replace '(\\*)"','$1$1\\"' -replace '(\\+)$','$1$1') + '"'
}
# v0.3.49 (audit): Add-Type compiles C# and the compiler drops a randomly
# named, UNSIGNED dll into %TEMP% while it works. An AV that scans that
# folder (Avast) flags the fresh dll as a trojan and either deletes it or
# BLOCKS the whole compile. The Layout editor (paint tools), the cut/blend
# helpers and the native window helper are compiled at RUNTIME, so a blocked
# compile took the editor - and its resize handles - down with it. The
# compiler's temp folder is redirected to a folder next to the app, so the
# scratch dll never lands in %TEMP% where the scanners watch first. This is
# only a safety net now: nothing is compiled at startup any more.
# v0.3.49 (audit): no black console box behind the window. The P/Invoke that
# used to hide it needs the C# compiler, and AV software blocks that compile
# (the compiler's fresh dll in %TEMP% is flagged as a trojan). So the
# console is hidden the way the .vbs launcher does it: relaunch ourselves
# without a console window and let this process exit. No compiler, no dll,
# nothing for the scanner to find.
#   SGSG_SHOW_CONSOLE=1  keeps the console (for debugging)
if(-not $SgHiddenConsole -and $env:SGSG_SHOW_CONSOLE -ne '1' -and $env:SGSG_HIDDEN -ne '1'){
    try {
        $sgSelf=[string]$PSCommandPath
        if($sgSelf -and (Test-Path -LiteralPath $sgSelf)){
            $sgExe=$null
            try { $sgExe=[string][System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName } catch {}
            if(-not $sgExe){ try { $sgExe=(Join-Path $PSHOME 'powershell.exe') } catch {} }
            if($sgExe -and (Test-Path -LiteralPath $sgExe)){
                $env:SGSG_HIDDEN='1'
                # -SgHiddenConsole also goes on the command line: an argument
                # cannot get lost like an environment variable, so the hidden
                # copy can never relaunch itself in a loop.
                # Minimized, NOT hidden: a console app's windows are owned by
                # the console window, so a hidden console (SW_HIDE) makes
                # Sootglass's own window invisible as well. A minimized console
                # keeps the black box off the desktop and the window visible.
                # v0.3.50: Quote-ProcessArgument here - Start-Process does NOT
                # quote ArgumentList elements, so a space in the install path
                # ('F:\Moss v2') split the -File argument and the relaunched
                # copy died with "file does not have a .ps1 extension". Only
                # installs with a space in the folder name ever hit this.
                Start-Process -FilePath $sgExe -ArgumentList '-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',(Quote-ProcessArgument $sgSelf),'-SgHiddenConsole' -WindowStyle Minimized | Out-Null
                exit 0
            }
        }
    } catch {}
}
$script:SgCompileTemp = $null
try {
    # v0.3.50 fix (user: 'not enough space on drive X? why is it picking
    # X?'): the small agent scratch SSD on X: was tried FIRST here, which
    # silently moved the WHOLE app temp - engine update staging, model
    # downloads, backup restores - onto that 16 GB drive; the updater
    # then correctly refused with 'not enough free disk space' on X:.
    # This redirect only exists to keep the compiler's scratch dll out
    # of the AV-watched Windows temp - the app folder's own tmp does
    # that job. If it is unwritable (read-only install folder), TEMP
    # stays the Windows default (previous behavior).
    $sgTempCandidates = @()
    $sgTempCandidates += (Join-Path $script:AppRoot 'tmp')
    foreach($sgCand in $sgTempCandidates){
        try { if(-not (Test-Path -LiteralPath $sgCand)){ New-Item -ItemType Directory -Path $sgCand -Force | Out-Null } } catch { continue }
        if(Test-Path -LiteralPath $sgCand){ $script:SgCompileTemp = $sgCand; break }
    }
    if($script:SgCompileTemp){ $env:TEMP = $script:SgCompileTemp; $env:TMP = $script:SgCompileTemp }
} catch {}
# The launcher console is hidden at the end of the definitions (just before
# any UI appears), so the password prompt and every window run without a
# visible console. Startup problems still surface: a top-level try/catch
# shows a message box and writes a log file.
$script:AppVersion = '0.3.57'  # v0.3.57: keyboard shortcuts + Log&report dialog + Options-menu reorder
$script:ConfigDir = Join-Path $script:AppRoot 'config'
$script:ConfigFile = Join-Path $script:ConfigDir 'settings.json'
$script:Settings = [ordered]@{ Backend = 'Auto'; BackendSelectionSaved = $false; EnginePath = (Join-Path $script:AppRoot 'bin\sd-cli.exe'); HardwareSetupComplete = $false; ImageStyle = 'Photorealistic'; PreferredGpuIndex = -1; PreferredGpuName = ''; ShowEngineCommandLine = '1'; SafeMode = $false; PowerSaver = 'Off'; KeepRestore = 'Full'; SetupDialogSeen = $false }
$script:HistoryPassphrase = $null
# POWER SAVER (v0.2.5): top-level setter because menu click handlers run in
# closures where '$script:' may not reach the app scope (same rule the GPU
# scan follows with Set-SgInventory).
function Set-SgPowerSaver([string]$Mode) {
    if (@('Off','Gentle','Max saving') -notcontains $Mode) { $Mode = 'Off' }
    $script:Settings.PowerSaver = $Mode
    # v0.3.50: best-effort with a logged failure - this also runs during
    # STARTUP, and an unwrapped throw there (read-only folder) killed the app.
    try { Save-Settings } catch { try { [void](Write-SgErrorLog 'Settings save failed (power saver)' ($_.Exception.Message)) } catch {} }
}
$script:HistoryLocked = $false
$script:SgConfigUnreadable = $false
$script:LockedHistoryEnvelope = $null
$script:HistoryPasswordVerifier = $null
$script:HistoryPlaintextEnabled = $false
# Cache of derived key material (PBKDF2, 250000 iterations): one full
# derivation takes a noticeable moment on the UI thread, and it used to run
# AGAIN for every single encrypt/decrypt - saving settings, writing each
# image sidecar, every wrong code attempt. Each new envelope also has its own
# random salt for HKDF key derivation, plus a random IV.
$script:SgKdfCache = @{}
$script:SgFastestCudaProbed = $false
$script:HistoryEnabled = $true
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# --- v0.2.2: dark theme for the native dropdowns --------------------------------
# WinForms draws a ComboBox with the WINDOWS theme whenever visual styles are
# enabled, so BackColor/ForeColor are IGNORED: every dropdown showed up as a
# bright white box inside the dark Sootglass window (Visual style, Resolution,
# Images, the speed mode and the prompt-history list). The themed drop-down
# button was also painted by the system itself, and at 175 % scaling that
# button landed a few pixels off the field, so the combo looked split in two.
# FlatStyle=Flat makes WinForms paint the whole control itself - dark field,
# no system button - and the small chevron overlay below takes the place of
# the pale button that FlatStyle still leaves at the right edge.
function Set-SgComboTheme([System.Windows.Forms.ComboBox]$Combo,[System.Windows.Forms.Control]$Parent){
    $field=[System.Drawing.Color]::FromArgb(16,21,30)
    $text=[System.Drawing.Color]::FromArgb(230,236,245)
    $line=[System.Drawing.Color]::FromArgb(70,85,110)
    try {
        $Combo.FlatStyle=[System.Windows.Forms.FlatStyle]::Flat
        $Combo.BackColor=$field
        $Combo.ForeColor=$text
    } catch { return }
    # Owner-draw the open list as well: a DropDownList renders its popup
    # with the system list colours, which would flash a white box over the
    # dark window every time a dropdown is opened. (The editable Images
    # combo keeps the standard list - its popup is typed into.)
    if ($Combo.DropDownStyle -eq [System.Windows.Forms.ComboBoxStyle]::DropDownList) {
        try {
            $Combo.DrawMode=[System.Windows.Forms.DrawMode]::OwnerDrawFixed
            $Combo.ItemHeight=18
            $Combo.Add_DrawItem({
                param($sender,$e)
                $g=$e.Graphics
                $b=$e.Bounds
                # The selected row keeps a clear highlight - filling every row
                # with the field colour would otherwise hide it completely.
                $isSel=(($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
                # v0.3.46 NIT fix: the four brushes used to be re-created on
                # EVERY drawn row (GDI churn, brushes were never disposed).
                # Cache them once in the combo's Tag and dispose with the combo.
                if(-not $sender.Tag){
                    $sender.Tag=@((New-Object System.Drawing.SolidBrush($field)),
                                  (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(45,112,173))),
                                  (New-Object System.Drawing.SolidBrush($text)),
                                  (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,255,255))))
                    $sender.Add_Disposed({ try { foreach($bX in $sender.Tag){ $bX.Dispose() } } catch {} }.GetNewClosure())
                }
                $bg=$field; $fg=$text
                if($isSel){ $bg=[System.Drawing.Color]::FromArgb(45,112,173); $fg=[System.Drawing.Color]::FromArgb(255,255,255) }
                $g.FillRectangle($sender.Tag[[int]$isSel],$b)
                $txt=''
                if($e.Index -lt 0){ $txt=[string]$sender.Text } else { $txt=[string]$sender.Items[$e.Index] }
                $br=$sender.Tag[(2+[int]$isSel)]
                $fmt=New-Object System.Drawing.StringFormat
                $fmt.LineAlignment=[System.Drawing.StringAlignment]::Center
                $fmt.Trimming=[System.Drawing.StringTrimming]::EllipsisCharacter
                $fmt.FormatFlags=([System.Drawing.StringFormatFlags]::LineLimit -bor [System.Drawing.StringFormatFlags]::NoWrap)
                $rect=New-Object System.Drawing.RectangleF(($b.X+4),($b.Y+0.5),($b.Width-8),($b.Height-1))
                $g.DrawString($txt,$sender.Font,$br,$rect,$fmt)
                $fmt.Dispose()
            }.GetNewClosure())
        } catch {}
    }
    if (-not $Parent) { $Parent=$Combo.Parent }
    if (-not $Parent) { return }
    $arrowW=22
    $ov=New-Object System.Windows.Forms.Panel
    $ov.Name='sgComboChevron'
    $ov.BackColor=$field
    $ov.TabStop=$false
    # v0.3.46 (user: 'fatter white under the arrow'): the overlay used to be
    # 1px SHORT (Height-1), leaving a white sliver of the editable combo's
    # system edit frame peeking out under the arrow. Full height now.
    $ov.Size=New-Object System.Drawing.Size($arrowW,([int]$Combo.Height))
    $ov.Location=New-Object System.Drawing.Point(([int]$Combo.Left+[int]$Combo.Width-$arrowW),[int]$Combo.Top)
    $ov.Add_Paint({
        param($s,$e)
        $g=$e.Graphics
        # v0.3.53: both GDI objects are disposed now - the brush was created
        # inline and leaked on every repaint of every themed combo.
        $bgBrush=New-Object System.Drawing.SolidBrush($field)
        $pen=New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(170,188,214),1.6)
        try {
            $g.FillRectangle($bgBrush,$s.ClientRectangle)
            $cx=[int]($s.ClientRectangle.Width/2); $cy=[int]($s.ClientRectangle.Height/2)
            $g.DrawLines($pen,@((New-Object System.Drawing.Point(($cx-4),($cy-2))),(New-Object System.Drawing.Point($cx,($cy+3))),(New-Object System.Drawing.Point(($cx+4),($cy-2)))))
        } finally {
            $pen.Dispose(); $bgBrush.Dispose()
        }
    }.GetNewClosure())
    $ov.Add_MouseDown({ param($s,$e) $Combo.Focus(); try { $Combo.DroppedDown=$true } catch {} }.GetNewClosure())
    $Parent.Controls.Add($ov)
    $Parent.Controls.SetChildIndex($ov,0)
    $sync={ $ov.Location=New-Object System.Drawing.Point(([int]$Combo.Left+[int]$Combo.Width-[int]$ov.Width),[int]$Combo.Top) }.GetNewClosure()
    $Combo.Add_LocationChanged($sync)
    $Combo.Add_SizeChanged($sync)
    # v0.3.46: an EDITABLE combo (DropDown) renders its system edit frame as
    # a stubborn WHITE 1px left border on the dark theme (DropDownList combos
    # are borderless and unaffected). Cover it with a 2px dark edge mask,
    # kept glued to the combo's left edge like the chevron overlay.
    if ($Combo.DropDownStyle -eq [System.Windows.Forms.ComboBoxStyle]::DropDown) {
        $lm=New-Object System.Windows.Forms.Panel
        $lm.Name='sgComboEdgeMask'
        $lm.BackColor=$field
        $lm.TabStop=$false
        $lm.Size=New-Object System.Drawing.Size(2,([int]$Combo.Height))
        $lm.Location=New-Object System.Drawing.Point(([int]$Combo.Left-1),[int]$Combo.Top)
        $lm.Add_Paint({
            param($s,$e)
            $g=$e.Graphics
            # v0.3.53: cache the brush on the panel instead of allocating one
            # per repaint (second of the two per-paint leak sites).
            $lm=$s
            $bgBrush=$lm.Tag
            if(-not $bgBrush){ $bgBrush=New-Object System.Drawing.SolidBrush($field); $lm.Tag=$bgBrush }
            $g.FillRectangle($bgBrush,$s.ClientRectangle)
        }.GetNewClosure())
        $Parent.Controls.Add($lm)
        $Parent.Controls.SetChildIndex($lm,0)
        $sync2={
            $lm.Size=New-Object System.Drawing.Size(2,[int]$Combo.Height)
            $lm.Location=New-Object System.Drawing.Point(([int]$Combo.Left-1),[int]$Combo.Top)
        }.GetNewClosure()
        $Combo.Add_LocationChanged($sync2)
        $Combo.Add_SizeChanged($sync2)
    }
}


# SINGLE INSTANCE: launching the .bat twice would run two complete Sootglass apps
# against the SAME settings.json and output folder - the instances overwrite
# each other's settings and compete for the same GPU memory (renders fail
# out-of-memory). A named mutex makes the second launch refuse politely.
# Windows releases the mutex automatically when the process exits, even
# after a crash, so a stuck Sootglass can never lock the folder permanently.
# v0.3.53: a per-session (Local\) mutex allowed two Windows sessions (fast
# user switching / RDP) to run two instances against the SAME settings and
# output folder - they would corrupt each other's settings.json. The
# Global\ namespace covers all sessions; a restricted system that refuses
# it falls back to the old per-session name.
try { $script:InstanceMutex = New-Object System.Threading.Mutex($false, 'Global\Sootglass-Studio-Instance') } catch { $script:InstanceMutex = New-Object System.Threading.Mutex($false, 'Sootglass-Studio-Instance') }
$instanceAcquired = $false
try { $instanceAcquired = $script:InstanceMutex.WaitOne(0, $false) } catch [System.Threading.AbandonedMutexException] { $instanceAcquired = $true }
if (-not $instanceAcquired) {
    [System.Windows.Forms.MessageBox]::Show('Sootglass is already running. Only one instance may use this folder at a time - two instances would overwrite each other''s settings and compete for the same GPU memory.','Sootglass Studio',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    exit 0
}

function Hide-SgConsoleWindow {
    # v0.3.49 (audit): NO C# helper here any more. The P/Invoke version
    # compiled a small dll on EVERY start, and AV software flags a freshly
    # compiled unsigned dll as a trojan (Avast even blocked the compile,
    # which killed the Layout editor's resize handles). The console is
    # shrunk to nothing with the built-in RawUI instead - no compiler, no
    # dll, nothing for the scanner to find. The .bat and .vbs launchers
    # start Sootglass without a console window anyway.
    # v0.3.49: the console is only ever MINIMIZED, never hidden (a hidden
    # console also hides Sootglass's own window - Windows treats a console
    # app's windows as owned by the console window). PowerShell's own startup
    # resize un-minimizes the console into a small visible box, so the shrink
    # below always runs and parks the console at 1x1 - a dot in the corner,
    # not a black box behind the app.
    try {
        $raw=$Host.UI.RawUI
        $raw.WindowTitle=''
        $raw.BufferSize=New-Object System.Management.Automation.Host.Size(1,1)
        $raw.WindowSize=New-Object System.Management.Automation.Host.Size(1,1)
    } catch {}
}

function Show-SgHelperBlocked([string]$Feature) {
    # v0.3.49: the helper library is compiled ONLY when a feature needs it,
    # so a blocked compiler costs exactly one feature - not the whole app.
    # Say which one, instead of failing silently.
    try {
        [void][System.Windows.Forms.MessageBox]::Show('Sootglass could not compile its small helper library, so '+$Feature+' is unavailable. Security software most likely blocked the C# compiler.'+"`r`n`r`n"+'In Avast: Settings > Virus Protection > Exclusions > add the Sootglass folder, then try again. Everything else keeps working.','Sootglass Studio',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)
    } catch {}
    try { [void](Write-SgErrorLog 'Sootglass helper compile blocked' $Feature) } catch {}
}

function Get-SgHistoryPassphrase([bool]$Create,[string]$Purpose='history',[System.Windows.Forms.Form]$Owner=$null) {
    # A call site that passes $null (older code did) would render the sentence
    # with a missing word ('Enter the  code.') - fall back to 'history'.
    if([string]::IsNullOrWhiteSpace($Purpose)){ $Purpose='history' }
    # v0.3.50: restyled to match the setup/generator theme (header bar, larger
    # title, wider fields) instead of the old plain gray-looking box.
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = if ($Create) { "Set $Purpose code" } else { "Enter $Purpose code" }
    $dialog.ClientSize = if ($Create) { New-Object System.Drawing.Size(500,268) } else { New-Object System.Drawing.Size(500,200) }
    $dialog.Font=New-Object System.Drawing.Font('Segoe UI',9); $dialog.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $dialog.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $dialog.StartPosition='CenterParent'; $dialog.FormBorderStyle='FixedDialog'; $dialog.MaximizeBox=$false; $dialog.MinimizeBox=$false
    $head=New-Object System.Windows.Forms.Panel; $head.Dock='Top'; $head.Height=if ($Create) { 40 } else { 34 }; $head.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $dialog.Controls.Add($head)
    $headTitle=New-Object System.Windows.Forms.Label; $headTitle.Text=if ($Create) { "SET $Purpose CODE" } else { "ENTER $purpose CODE" }; $headTitle.Text=$headTitle.Text.ToUpper(); $headTitle.Font=New-Object System.Drawing.Font('Segoe UI Semibold',10,[System.Drawing.FontStyle]::Bold); $headTitle.ForeColor=[System.Drawing.Color]::FromArgb(142,158,181); $headTitle.AutoSize=$true; $headTitle.Location=New-Object System.Drawing.Point(16,8); $head.Controls.Add($headTitle)
    # v0.3.52 (user: the dialog repeats 'history code' three times): title and
    # banner already say it - the label carries the actual rules instead.
    $label = New-Object System.Windows.Forms.Label; $label.Text = if ($Create) { "4 to 16 characters. Letters and numbers in ANY language are fine (æøå, 中文, ...), and so are common symbols. Not allowed: spaces and invisible characters." } else { "Type the code that unlocks your saved prompts." }; $labelTopY = if ($Create) { 52 } else { 44 }; $label.Location=New-Object System.Drawing.Point(18,$labelTopY); $label.Size=New-Object System.Drawing.Size(464,42); $dialog.Controls.Add($label)
    $first = New-Object System.Windows.Forms.TextBox; $firstY = if ($Create) { 100 } else { 92 }; $first.Location=New-Object System.Drawing.Point(18,$firstY); $first.Size=New-Object System.Drawing.Size(464,25); $first.AccessibleName="$Purpose code"; $first.TabIndex=0; $first.BackColor=[System.Drawing.Color]::FromArgb(24,30,42); $first.ForeColor=$dialog.ForeColor; $first.BorderStyle='FixedSingle'; $first.UseSystemPasswordChar=$true; $dialog.Controls.Add($first)
    $confirm = $null
    if ($Create) { $confirmLabel=New-Object System.Windows.Forms.Label; $confirmLabel.Text='Confirm code'; $confirmLabel.Location=New-Object System.Drawing.Point(18,132); $confirmLabel.Size=New-Object System.Drawing.Size(150,18); $dialog.Controls.Add($confirmLabel); $confirm = New-Object System.Windows.Forms.TextBox; $confirm.Location=New-Object System.Drawing.Point(18,152); $confirm.Size=New-Object System.Drawing.Size(464,25); $confirm.AccessibleName="Confirm $Purpose code"; $confirm.TabIndex=1; $confirm.BackColor=$first.BackColor; $confirm.ForeColor=$first.ForeColor; $confirm.BorderStyle='FixedSingle'; $confirm.UseSystemPasswordChar=$true; $dialog.Controls.Add($confirm) }
    # v0.3.50: live strength hint while typing (create mode only). The crypto
    # is PBKDF2 (SHA-256 on v3 envelopes; SHA-1 on legacy v1/v2) 250k +
    # AES-256 + HMAC, so the ONLY realistic weakness is a
    # memorable code - show the user what their code costs to brute force.
    $sgStrength = $null
    if ($Create) {
        $sgStrength=New-Object System.Windows.Forms.Label; $sgStrength.Location=New-Object System.Drawing.Point(18,184); $sgStrength.Size=New-Object System.Drawing.Size(464,36); $sgStrength.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $dialog.Controls.Add($sgStrength)
        $first.Add_TextChanged({
            $t=[string]$first.Text; $n=$t.Length
            $classes=0; if($t -cmatch '[a-z]'){$classes++}; if($t -cmatch '[A-Z]'){$classes++}; if($t -match '[0-9]'){$classes++}; if($t -notmatch '[a-zA-Z0-9]'){$classes++}
            $alpha=@('','lowercase only','two character types','three character types','full keyboard')[$classes]
            if($n -eq 0){ $msg='Type a code - longer is stronger; 12+ mixed characters is uncrackable.'; $col=[System.Drawing.Color]::FromArgb(145,161,185) }
            elseif($n -lt 8){ $msg=("Short ($n characters, $alpha) - guessed fast. Aim for 12+ mixed characters. (No liability if someone cracks it in 2 minutes - the AI that wrote this says so.)"); $col=[System.Drawing.Color]::FromArgb(255,140,110) }
            elseif($n -lt 12){ $msg=("Okay ($n characters, $alpha) - decent, but 12+ mixed characters would be safer."); $col=[System.Drawing.Color]::FromArgb(255,214,102) }
            elseif($n -lt 16){ $msg=("Strong ($n characters, $alpha) - a GPU farm would be at it for tens of thousands of years."); $col=[System.Drawing.Color]::FromArgb(140,220,150) }
            else { $msg=("Excellent ($n characters, $alpha) - brute-forcing this outlives the universe. :-)"); $col=[System.Drawing.Color]::FromArgb(140,220,150) }
            $sgStrength.Text=$msg; $sgStrength.ForeColor=$col
        }.GetNewClosure())
    }
    $ok=New-Object System.Windows.Forms.Button; $ok.Text='Continue'; $btnY = if ($Create) { 222 } else { 150 }; $ok.Location=New-Object System.Drawing.Point(200,$btnY); $ok.Size=New-Object System.Drawing.Size(130,34); $ok.TabIndex=2; $ok.FlatStyle='Flat'; $ok.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $ok.ForeColor=[System.Drawing.Color]::White; $ok.DialogResult=[System.Windows.Forms.DialogResult]::OK; $dialog.Controls.Add($ok)
    $cancel=New-Object System.Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.Location=New-Object System.Drawing.Point(352,$btnY); $cancel.Size=New-Object System.Drawing.Size(130,34); $cancel.TabIndex=3; $cancel.FlatStyle='Flat'; $cancel.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $cancel.ForeColor=$dialog.ForeColor; $cancel.DialogResult=[System.Windows.Forms.DialogResult]::Cancel; $dialog.Controls.Add($cancel); $dialog.AcceptButton=$ok; $dialog.CancelButton=$cancel
    # The code field must be ready for typing the moment the dialog appears.
    # Windows can take the foreground back right after the dialog's own Shown
    # event (startup without an owner window, or the parent activating), so a
    # retry timer keeps pulling the dialog to the foreground and focusing the
    # code field until it REALLY has focus (max ~2 s). The counter lives in
    # $dialog.Tag because scriptblock writes do not persist in function scope.
    $dialog.Add_Shown({ try { $dialog.Activate() } catch {}; [void]$first.Focus(); $first.Select() }.GetNewClosure())
    $focusTimer = New-Object System.Windows.Forms.Timer
    $focusTimer.Interval = 60
    $dialog.Tag=0
    $focusTimer.Add_Tick({
        $n=0
        if($dialog.Tag){ $n=[int]$dialog.Tag }
        $n++
        $dialog.Tag=$n
        if($first.Focused -or $n -gt 30){ $focusTimer.Stop(); return }
        try { $dialog.Activate() } catch {}
        [void]$first.Focus(); $first.Select()
    }.GetNewClosure())
    $focusTimer.Start()
    try {
        while ($dialog.ShowDialog($Owner) -eq [System.Windows.Forms.DialogResult]::OK) {
            $maxLength = if ($Create) { 16 } else { 64 }
            if ($first.Text.Length -lt 4 -or $first.Text.Length -gt $maxLength) {
                $limit = if ($Create) { '4 to 16' } else { '4 to 64 (older codes may be longer)' }
                [System.Windows.Forms.MessageBox]::Show("Use $limit characters.",'Code length') | Out-Null
                continue
            }
            # v0.3.50: any language's letters and digits are allowed (a Chinese
            # user's keyboard keeps working for Chinese; æøå and Cyrillic too).
            # Rejected: SPACES and invisible/separator/format characters - those
            # look right but never match, especially through IME input.
            # ENTER mode stays permissive: legacy codes must still open.
            $sgBadChar = [regex]::Match($first.Text,'[^\p{L}\p{Nd}!@#$%^&*()\-_=+\[\]{};:''",.<>/\\|`~?+]')
            if ($Create -and $sgBadChar.Success) {
                $shown = if ($sgBadChar.Value -match '\s') { 'a space or invisible character' } else { ('"' + $sgBadChar.Value + '"') }
                [System.Windows.Forms.MessageBox]::Show(("$shown is not allowed. Use letters and numbers in ANY language (no spaces or invisible characters), plus these symbols:`r`n!@#`$%^&*()-_=+[]{};:'`",.<>/\|`~?+"),'Character not allowed') | Out-Null
                continue
            }
            if ($Create -and $first.Text -cne $confirm.Text) { [System.Windows.Forms.MessageBox]::Show('The two codes do not match.','Check code') | Out-Null; continue }
            return [string]$first.Text
        }
        return $null
    } finally { $dialog.Dispose() }
}

function Show-SgHistoryRecoveryChoice {
    $f=New-Object System.Windows.Forms.Form; $f.Text='Prompt history options'; $f.ClientSize=New-Object System.Drawing.Size(520,270); $f.Font=New-Object System.Drawing.Font('Segoe UI',9); $f.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $f.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $f.StartPosition='CenterScreen'; $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.MinimizeBox=$false
    $label=New-Object System.Windows.Forms.Label; $label.Text='The code was not accepted. Your saved prompts stay locked - nothing is lost. Choose how to continue.'; $label.Location=New-Object System.Drawing.Point(18,12); $label.Size=New-Object System.Drawing.Size(484,52); $f.Controls.Add($label)
    $items=@(@('Try again','retry'),@('Continue without typing the code (prompts stay locked)','skip'),@('Save future prompts as plain text (deletes the locked list)','plaintext'),@('Set a new code (deletes the locked list)','reset'),@('Turn history OFF (stops saving; deletes the locked list)','disable'))
    $positions=@(@(18,72),@(266,72),@(18,122),@(266,122),@(18,172))
    for($i=0;$i -lt $items.Count;$i++) { $b=New-Object System.Windows.Forms.Button; $b.Text=$items[$i][0]; $b.Location=New-Object System.Drawing.Point($positions[$i][0],$positions[$i][1]); $b.Size=New-Object System.Drawing.Size(236,40); $b.TabIndex=$i; $b.AccessibleName=[string]$items[$i][0]; $b.FlatStyle='Flat'; $b.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $b.ForeColor=$f.ForeColor; $choiceTag=[string]$items[$i][1]; $b.Add_Click({$f.Tag=$choiceTag;$f.Close()}.GetNewClosure()); $f.Controls.Add($b) }
    try { [void]$f.ShowDialog(); if($f.Tag){return [string]$f.Tag}; return 'skip' } finally { $f.Dispose() }
}

function Get-SgPayloadV2Keys([byte[]]$MasterKey,[byte[]]$Salt) {
    # HKDF-SHA512: give each envelope independent encryption and MAC keys
    # without repeating the expensive password derivation for every sidecar.
    $extract=[System.Security.Cryptography.HMACSHA512]::new($Salt)
    try { $prk=$extract.ComputeHash($MasterKey) } finally { $extract.Dispose() }
    $expand=[System.Security.Cryptography.HMACSHA512]::new([byte[]]$prk)
    try {
        $info=[System.Text.Encoding]::UTF8.GetBytes('Sootglass-PAYLOAD-V2')
        $input=New-Object byte[] ($info.Length+1)
        [System.Buffer]::BlockCopy($info,0,$input,0,$info.Length)
        $input[$input.Length-1]=1
        return $expand.ComputeHash($input)
    } finally { $expand.Dispose() }
}

# v0.3.53: PBKDF2 was derived with SHA-1 (the .NET Framework 4.x default).
# Envelope version 3 derives with SHA-256 where the runtime supports it
# (.NET 4.7.2+). v1/v2 envelopes keep verifying exactly as before.
function Get-SgPbkdf2([string]$Password,[byte[]]$Salt,[int]$Iterations,[bool]$PreferSha256) {
    if ($PreferSha256) {
        try { $d=[System.Security.Cryptography.Rfc2898DeriveBytes]::new($Password,$Salt,$Iterations,[System.Security.Cryptography.HashAlgorithmName]::SHA256); return $d } catch { $PreferSha256=$false }
    }
    return [System.Security.Cryptography.Rfc2898DeriveBytes]::new($Password,$Salt,$Iterations)
}

function Protect-SgPayload([string]$Text,[string]$Password) {
    $iterations=250000
    # Cache only the expensive password-derived master key. The distinct
    # per-envelope salt feeds HKDF, so separate payloads never reuse keys.
    $sgSha256 = $true
    try { $t=[System.Security.Cryptography.Rfc2898DeriveBytes]::new('sg',[byte[]]@(1,2),1000,[System.Security.Cryptography.HashAlgorithmName]::SHA256); $t.Dispose() } catch { $sgSha256 = $false }
    $cacheKey=('protect-'+$(if($sgSha256){'v3'}else{'v2'})+'|')+[string]$Password
    # v0.3.53: the cache is keyed by the plaintext password - bound its size
    # so a long session with many different codes cannot grow it without end.
    if ($script:SgKdfCache.Count -gt 8) { $script:SgKdfCache.Clear() }
    $cached=$script:SgKdfCache[$cacheKey]
    if ($null -eq $cached) {
        $masterSalt=New-Object byte[] 16
        $rng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($masterSalt) } finally { $rng.Dispose() }
        $derive=Get-SgPbkdf2 $Password $masterSalt $iterations $sgSha256
        try { $masterKey=$derive.GetBytes(64) } finally { $derive.Dispose() }
        $cached=@{ Salt=$masterSalt; Keys=$masterKey; Sha256=$sgSha256 }
        $script:SgKdfCache[$cacheKey]=$cached
    }
    $masterSalt=[byte[]]$cached.Salt
    $masterKey=[byte[]]$cached.Keys
    $salt=New-Object byte[] 16
    $rng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($salt) } finally { $rng.Dispose() }
    $keys=Get-SgPayloadV2Keys $masterKey $salt
    $iv=New-Object byte[] 16; $rngIv=[System.Security.Cryptography.RandomNumberGenerator]::Create(); $rngIv.GetBytes($iv); $rngIv.Dispose()
    $aes=[System.Security.Cryptography.Aes]::Create(); $aes.KeySize=256; $aes.Mode=[System.Security.Cryptography.CipherMode]::CBC; $aes.Padding=[System.Security.Cryptography.PaddingMode]::PKCS7; $aes.Key=$keys[0..31]; $aes.IV=$iv
    try { $enc=$aes.CreateEncryptor(); try { $cipher=$enc.TransformFinalBlock([System.Text.Encoding]::UTF8.GetBytes($Text),0,[System.Text.Encoding]::UTF8.GetByteCount($Text)) } finally { $enc.Dispose() } } finally { $aes.Dispose() }
    $authData=New-Object byte[] ($salt.Length+$iv.Length+$cipher.Length); [System.Buffer]::BlockCopy($salt,0,$authData,0,$salt.Length); [System.Buffer]::BlockCopy($iv,0,$authData,$salt.Length,$iv.Length); [System.Buffer]::BlockCopy($cipher,0,$authData,$salt.Length+$iv.Length,$cipher.Length)
    $hmac=[System.Security.Cryptography.HMACSHA256]::new([byte[]]$keys[32..63]); try { $mac=$hmac.ComputeHash($authData) } finally { $hmac.Dispose() }
    return ([ordered]@{ Version=$(if($sgSha256){3}else{2}); Iterations=$iterations; KdfSalt=[Convert]::ToBase64String($masterSalt); Salt=[Convert]::ToBase64String($salt); IV=[Convert]::ToBase64String($iv); Ciphertext=[Convert]::ToBase64String($cipher); MAC=[Convert]::ToBase64String($mac) } | ConvertTo-Json -Compress)
}

function Unprotect-SgPayload([string]$EnvelopeText,[string]$Password) {
    $envelope=$EnvelopeText | ConvertFrom-Json
    $version=[int]$envelope.Version
    if ($version -notin @(1,2,3) -or [int]$envelope.Iterations -lt 100000 -or [int]$envelope.Iterations -gt 1000000) { throw 'Unsupported encrypted history format.' }
    $salt=[Convert]::FromBase64String([string]$envelope.Salt); $iv=[Convert]::FromBase64String([string]$envelope.IV); $cipher=[Convert]::FromBase64String([string]$envelope.Ciphertext); $expected=[Convert]::FromBase64String([string]$envelope.MAC)
    if ($version -eq 1) {
        # Existing saved history and sidecars use PBKDF2 directly with Salt.
        $cacheKey='unprotect-v1|'+[string]$Password+'|'+[string]$envelope.Salt+'|'+[int]$envelope.Iterations
        $keys=$script:SgKdfCache[$cacheKey]
        if ($null -eq $keys) {
            $derive=[System.Security.Cryptography.Rfc2898DeriveBytes]::new($Password,$salt,[int]$envelope.Iterations)
            try { $keys=$derive.GetBytes(64) } finally { $derive.Dispose() }
            $script:SgKdfCache[$cacheKey]=[byte[]]$keys
        }
    } else {
        $kdfSalt=[Convert]::FromBase64String([string]$envelope.KdfSalt)
        $cacheKey='unprotect-v'+$version+'|'+[string]$Password+'|'+[string]$envelope.KdfSalt+'|'+[int]$envelope.Iterations
        $masterKey=$script:SgKdfCache[$cacheKey]
        if ($null -eq $masterKey) {
            # v0.3.53: version 3 envelopes derive with SHA-256; v2 keeps SHA-1.
            $derive=Get-SgPbkdf2 $Password $kdfSalt ([int]$envelope.Iterations) ($version -eq 3)
            try { $masterKey=$derive.GetBytes(64) } finally { $derive.Dispose() }
            $script:SgKdfCache[$cacheKey]=[byte[]]$masterKey
        }
        $keys=Get-SgPayloadV2Keys ([byte[]]$masterKey) $salt
    }
    $keys=[byte[]]$keys
    $authData=New-Object byte[] ($salt.Length+$iv.Length+$cipher.Length); [System.Buffer]::BlockCopy($salt,0,$authData,0,$salt.Length); [System.Buffer]::BlockCopy($iv,0,$authData,$salt.Length,$iv.Length); [System.Buffer]::BlockCopy($cipher,0,$authData,$salt.Length+$iv.Length,$cipher.Length)
    $hmac=[System.Security.Cryptography.HMACSHA256]::new([byte[]]$keys[32..63]); try { $actual=$hmac.ComputeHash($authData) } finally { $hmac.Dispose() }
    $diff=$actual.Length -bxor $expected.Length; for($i=0;$i -lt [Math]::Min($actual.Length,$expected.Length);$i++){ $diff=$diff -bor ($actual[$i] -bxor $expected[$i]) }; if($diff -ne 0){ throw 'Incorrect password or damaged encrypted history.' }
    $aes=[System.Security.Cryptography.Aes]::Create(); $aes.KeySize=256; $aes.Mode=[System.Security.Cryptography.CipherMode]::CBC; $aes.Padding=[System.Security.Cryptography.PaddingMode]::PKCS7; $aes.Key=$keys[0..31]; $aes.IV=$iv
    try { $dec=$aes.CreateDecryptor(); try { $plain=$dec.TransformFinalBlock($cipher,0,$cipher.Length) } finally { $dec.Dispose() } } finally { $aes.Dispose() }
    return [System.Text.Encoding]::UTF8.GetString($plain)
}

function Get-SgFlatHistoryItems($Value) {
    # v0.3.52 (user: 'the history keeps adding the previously typed prompts in
    # one single line' + 'a new prompt deletes the previously entered ones'):
    # PS 5.1 quirk, probe-verified - '["a","b"]' | ConvertFrom-Json yields ONE
    # nested Object[], NOT two strings, and @() does not unroll it. Every
    # unlock therefore stored the WHOLE history as a single blob element that
    # grew one level per session: the dropdown showed one merged line, and a
    # new prompt sat next to the blob so the old entries 'disappeared'.
    # Flatten recursively; strings survive, nested arrays dissolve, nulls and
    # empty strings drop, duplicates collapse. Applied at every place a saved
    # history enters memory - this also self-heals envelopes that were
    # written nested by earlier sessions.
    $out=@()
    foreach($item in @($Value)){
        if($null -eq $item){ continue }
        # SECOND PS 5.1 quirk (probe-verified): ConvertTo-Json serializes a
        # NESTED array (array inside array) as {'value':[...],'Count':N} - the
        # buried prompts live in the wrapper's 'value' property. Recurse into
        # it BEFORE anything gets stringified, and drop wrapper text that
        # earlier saves already mangled into a plain string.
        if($item -is [pscustomobject] -and $null -ne $item.PSObject.Properties['value']){
            $out+=@(Get-SgFlatHistoryItems $item.value)
            continue
        }
        if($item -is [System.Collections.IEnumerable] -and $item -isnot [string]){
            $out+=@(Get-SgFlatHistoryItems $item)
            continue
        }
        $t=[string]$item
        if($t -like '@{value=*'){ continue }
        if($t.Trim().Length -gt 0 -and $out -notcontains $t){ $out+=$t }
    }
    # plain return (no comma): the comma trick re-nests the array at every @() call site
    return $out
}

function Reset-SgHistoryPassword([System.Windows.Forms.Form]$Owner=$null,[switch]$TurnOn) {
    # v0.3.46: the warning now also names the sidecar re-key gap: image info
    # panels encrypted with the OLD code become permanently undecryptable.
    # v0.3.52 (wording audit): the same function also serves 'Turn history ON
    # with a code' from the OFF state - there nothing can be deleted (the list
    # is already empty) and there may be no OLD code at all, so the delete
    # warning would be false. A $TurnOn caller gets the honest turn-on text.
    $sgWarn='Setting this code DELETES all saved prompts - the list starts empty and cannot be recovered. Info panels of images generated before this still need the OLD code. Continue?'
    $sgTitle='Reset history code'
    if($TurnOn){
        $sgWarn='History turns ON. From now on prompts are saved ENCRYPTED with this code - nobody without the code can read them, and if you forget it they stay unreadable. Continue?'
        $sgTitle='Turn on history'
    }
    $answer=[System.Windows.Forms.MessageBox]::Show($sgWarn,$sgTitle,[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return $false}
    $newPassword=Get-SgHistoryPassphrase $true 'history' $Owner
    if(-not $newPassword){return $false}
    $script:HistoryPassphrase=$newPassword
    $script:HistoryPasswordVerifier=Protect-SgPayload 'Sootglass-HISTORY-PASSWORD-CHECK-V1' $newPassword
    # The old code's cached key material is dead weight after a reset.
    $script:SgKdfCache.Clear()
    $script:HistoryLocked=$false
    $script:LockedHistoryEnvelope=$null
    $script:HistoryEnabled=$true
    $script:HistoryPlaintextEnabled=$false
    $script:Settings.PromptHistory=@()
    return (Save-Settings)
}

function Disable-SgHistoryPassword {
    $answer=[System.Windows.Forms.MessageBox]::Show('The saved prompts cannot be unlocked without the code and will be deleted. From now on prompts are saved as PLAIN TEXT in settings.json - anyone with that file can read them. Continue?','Turn off history code',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return $false}
    # v0.3.50: turning the code off is an explicit choice - remember it so the
    # first-run jump never pops the creation dialog again for this decision.
    $script:Settings.HistoryPromptAsked = $true
    $script:HistoryPassphrase=$null
    $script:HistoryPasswordVerifier=$null
    $script:HistoryLocked=$false
    $script:LockedHistoryEnvelope=$null
    $script:HistoryEnabled=$true
    $script:HistoryPlaintextEnabled=$true
    $script:SgKdfCache.Clear()
    $script:Settings.PromptHistory=@()
    return (Save-Settings)
}

function Disable-SgHistory {
    $answer=[System.Windows.Forms.MessageBox]::Show('This DELETES all saved prompts and stops Sootglass from saving future ones. You can turn history back on any time. Continue?','Turn off prompt history',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return $false}
    # v0.3.50: same as above - an explicit no is a decision, not 'never asked'.
    $script:Settings.HistoryPromptAsked = $true
    $script:HistoryEnabled=$false
    $script:HistoryLocked=$false
    $script:LockedHistoryEnvelope=$null
    $script:HistoryPassphrase=$null
    $script:HistoryPasswordVerifier=$null
    $script:HistoryPlaintextEnabled=$false
    $script:SgKdfCache.Clear()
    $script:Settings.PromptHistory=@()
    return (Save-Settings)
}

# v0.3.46 fix (2026-11-27): the -UnlockHistory switch was dead - no caller
# ever passed it, so the unlock loop and the legacy plaintext migration
# branch inside this function could never run. The LIVE unlock prompt is
# raised once from the generator's Shown event (it uses
# $script:LockedHistoryEnvelope set here); Load-Settings only records the
# locked state.
function Load-Settings {
    if (Test-Path -LiteralPath $script:ConfigFile) {
        try {
            $saved = Get-Content -LiteralPath $script:ConfigFile -Raw | ConvertFrom-Json
            # Old settings files can still carry keys of removed features (e.g. the
            # improve subsystem). Unknown keys are simply ignored - they are not
            # copied into the live settings and not written back on save.
            $ignoredKeys = @('PromptHistory','PromptHistoryProtected','HistoryPasswordVerifier','PromptHistoryEnabled','PromptHistoryPlaintextEnabled','AdultAccessVerifier','AdultCodeSetup','ChildProfiles','SharpenFinish','EnhanceVarySeed','HideRenderCopies','ImproveStrength','OffloadToCpu')
            foreach ($p in $saved.PSObject.Properties) {
                if ($p.Name -notin $ignoredKeys) { $script:Settings[$p.Name] = $p.Value }
            }
            if ($saved.HistoryPasswordVerifier) { $script:HistoryPasswordVerifier=[string]$saved.HistoryPasswordVerifier }
            if ($saved.PSObject.Properties.Name -contains 'PromptHistoryEnabled') { $script:HistoryEnabled=[bool]$saved.PromptHistoryEnabled }
            if ($saved.PSObject.Properties.Name -contains 'PromptHistoryPlaintextEnabled') { $script:HistoryPlaintextEnabled=[bool]$saved.PromptHistoryPlaintextEnabled }
            if ($script:HistoryEnabled -and $saved.PromptHistoryProtected) {
                # A code is set: keep the encrypted envelope and ask for the
                # code ONCE from the generator's Shown event. Generation is
                # NEVER blocked. (The unlock loop used to live here but was
                # unreachable - no caller passed -UnlockHistory.)
                $script:LockedHistoryEnvelope = [string]$saved.PromptHistoryProtected
                $script:HistoryLocked=$true
                $script:Settings.PromptHistory=@()
            } elseif ($script:HistoryEnabled -and $script:HistoryPlaintextEnabled -and $saved.PSObject.Properties.Name -contains 'PromptHistory') {
                $script:Settings.PromptHistory = @($saved.PromptHistory)
            }
            # Older builds could leave CPU selected as a fallback default.
            # Migrate that legacy default to Auto once; explicit new selections are preserved.
            if (($saved.PSObject.Properties.Name -notcontains 'BackendSelectionSaved' -or -not [bool]$saved.BackendSelectionSaved) -and [string]$script:Settings.Backend -eq 'CPU') {
                $script:Settings.Backend = 'Auto'
            }
        } catch {
            # v0.3.52 (user: 'no code prompt after restart - not every time'):
            # an unreadable settings file used to only Write-Warning (into a
            # console the user never sees) and continue with defaults - the
            # NEXT save then rewrote the file WITHOUT the encrypted history
            # and permanently erased it. Log it properly and mark the state,
            # so Save-Settings re-attaches the history keys it did not manage.
            try { [void](Write-SgErrorLog 'Settings could not be read' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.GetType().FullName+': '+$_.Exception.Message)) } catch {}
            $script:SgConfigUnreadable=$true
        }
    }
}
function Save-Settings {
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null }
    $persist = [ordered]@{}
    foreach ($key in $script:Settings.Keys) { if ($key -ne 'PromptHistory') { $persist[$key] = $script:Settings[$key] } }
    $persist.PromptHistoryEnabled=[bool]$script:HistoryEnabled
    $persist.PromptHistoryPlaintextEnabled=[bool]($script:HistoryEnabled -and $script:HistoryPlaintextEnabled -and -not $script:HistoryLocked)
    # v0.3.52: flatten BEFORE encrypting - a flat string array is the only
    # shape ConvertTo-Json round-trips without the {'value':...,'Count':N}
    # nested-array wrapper, so the envelope can never grow a nesting level
    # again even if corrupted state reaches this point.
    $history = @(Get-SgFlatHistoryItems $script:Settings.PromptHistory)
    if (-not $script:HistoryEnabled) {
        # Disabled means no prompt history or password verifier is persisted.
    } elseif ($script:HistoryLocked) {
        # A code is set but was not entered: keep the encrypted envelope and
        # ask for the code at the next startup. Generation is NEVER blocked.
        if ($script:LockedHistoryEnvelope) { $persist.PromptHistoryProtected = $script:LockedHistoryEnvelope }
    } elseif ($script:HistoryPassphrase -and $script:HistoryPasswordVerifier) {
        # Code entered and unlocked: history stays encrypted.
        $historyJson = ConvertTo-Json -InputObject $history -Compress
        $persist.PromptHistoryProtected = Protect-SgPayload ([string]$historyJson) $script:HistoryPassphrase
        $persist.HistoryPasswordVerifier=$script:HistoryPasswordVerifier
    } elseif ($script:HistoryPlaintextEnabled) {
        $persist.PromptHistory = $history
    } else {
        # Without a configured history code, recent prompts stay in memory
        # for this session only and are never written to settings.json.
        # v0.3.52 (user: 'no code prompt after restart - not every time'):
        # this branch also catches a CORRUPTED state (enabled, unlocked, no
        # code, not plain). It used to silently drop the verifier and the
        # encrypted envelope - forgetting the code and erasing the history.
        # Keep whatever still exists and say so in the log instead.
        if($script:HistoryPasswordVerifier){
            $persist.HistoryPasswordVerifier=$script:HistoryPasswordVerifier
            try { [void](Write-SgErrorLog 'History state inconsistency - the code was kept' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+'Enabled='+$script:HistoryEnabled+' Locked='+$script:HistoryLocked+' Code entered='+[bool]$script:HistoryPassphrase+' Verifier=present Plain='+$script:HistoryPlaintextEnabled)) } catch {}
        }
        if($script:LockedHistoryEnvelope){ $persist.PromptHistoryProtected=$script:LockedHistoryEnvelope }
    }
    # v0.3.52: if the file could not be READ at startup, defaults are in
    # memory and the branches above omit every history key - writing would
    # erase the encrypted history. Re-attach the previous file's history
    # keys that this save does not explicitly manage.
    if ($script:SgConfigUnreadable -and (Test-Path -LiteralPath $script:ConfigFile)) {
        try {
            $sgPrev = Get-Content -LiteralPath $script:ConfigFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            foreach($sgKey in @('PromptHistoryProtected','HistoryPasswordVerifier','PromptHistory')){
                if (($persist.Keys -notcontains $sgKey) -and ($sgPrev.PSObject.Properties.Name -contains $sgKey)) { $persist[$sgKey] = $sgPrev.$sgKey }
            }
        } catch { try { [void](Write-SgErrorLog 'History keys could not be re-attached after an unreadable settings file' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
    }
    $tmpCfg=Join-Path $script:ConfigDir ('settings.json.new-'+[guid]::NewGuid().ToString('N'))
    try { $persist | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tmpCfg -Encoding UTF8 -ErrorAction Stop; Move-Item -LiteralPath $tmpCfg -Destination $script:ConfigFile -Force -ErrorAction Stop } catch { try { Remove-Item -LiteralPath $tmpCfg -Force -ErrorAction SilentlyContinue } catch {}; throw }
    return $true
}

function Reset-SgSettings([System.Windows.Forms.Form]$Owner) {
    $answer=[System.Windows.Forms.MessageBox]::Show('Reset all Sootglass settings to their defaults? Sootglass will close so the defaults can be applied on the next launch. Model files, generated images, and saved prompt history/password will be preserved. Any active generation must finish first.','Reset all settings',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return $false}
    if($script:GenState -and $script:GenState.IsRunning){
        [System.Windows.Forms.MessageBox]::Show('Wait until the current generation finishes before resetting settings.','Generation in progress',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        return $false
    }
    try {
        $preserved=[ordered]@{}
        if(Test-Path -LiteralPath $script:ConfigFile){
            $saved=Get-Content -LiteralPath $script:ConfigFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            # Preserve encrypted history only; legacy plaintext prompts are
            # intentionally discarded when settings are reset.
            $historyKeys=@('PromptHistoryEnabled','PromptHistoryProtected','HistoryPasswordVerifier')
            foreach($key in $historyKeys){
                if($saved.PSObject.Properties.Name -contains $key){$preserved[$key]=$saved.$key}
            }
            if($saved.PromptHistoryPlaintextEnabled){
                $preserved.PromptHistoryPlaintextEnabled=$true
                if($saved.PSObject.Properties.Name -contains 'PromptHistory'){$preserved.PromptHistory=@($saved.PromptHistory)}
            }
        }
        if(-not(Test-Path -LiteralPath $script:ConfigDir)){New-Item -ItemType Directory -Path $script:ConfigDir -Force -ErrorAction Stop|Out-Null}
        $json=ConvertTo-Json -InputObject $preserved -Depth 5
        Set-Content -LiteralPath $script:ConfigFile -Value $json -Encoding UTF8 -ErrorAction Stop
    } catch {
        [System.Windows.Forms.MessageBox]::Show(("Settings could not be reset. Your current settings were not intentionally changed.`r`n`r`n"+$_.Exception.Message),'Reset failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
        return $false
    }
    [System.Windows.Forms.MessageBox]::Show('Settings are reset. Sootglass will now close; launch it again to use the defaults.','Settings reset',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
    $Owner.Tag='RESETSETTINGS'
    $Owner.Close()
    return $true
}

function Get-GpuInventory {
    $items = @()
    try {
        $controllers = Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop
        foreach ($c in $controllers) {
            $name = [string]$c.Name
            $pnp = [string]$c.PNPDeviceID
            $desc = [string]$c.Description
            $hay = "$name $desc $pnp"
            $vendor = 'Unknown'
            if ($hay -match '(?i)VEN_10DE|NVIDIA|GeForce|Quadro|Tesla') { $vendor = 'NVIDIA' }
            elseif ($hay -match '(?i)VEN_1002|VEN_1022|AMD|Radeon') { $vendor = 'AMD' }
            elseif ($hay -match '(?i)VEN_8086|Intel') { $vendor = 'Intel' }
            $isVirtual = $false
            if ($hay -match '(?i)virtual|indirect display|remote display|parsec|spacedesk|usb display|displaylink|mirage|idd') { $isVirtual = $true }
            # Hyper-V/VMware virtual graphics are reported as virtual adapters; keep them visible.
            # v0.3.50: tell a card running on the MICROSOFT FALLBACK driver
            # apart from one with the vendor's real driver, for every vendor.
            # DriverProviderName is often EMPTY (WMI quirk on some machines),
            # so the reliable signals are DriverVersion and InfFilename:
            #   vendor driver -> 32.0.15.xxxx (NVIDIA 561.09 numbering) from an
            #                    oemNN.inf installed by the vendor setup
            #   MS fallback   -> 10.0.x.x (the OS build) from BasicDisplay.inf
            # The fallback driver can display the desktop but has no compute
            # (no CUDA/HIP/SYCL) and is badly optimized for 3D.
            $drvProvider = [string]$c.DriverProviderName
            $drvVersion = [string]$c.DriverVersion
            $drvInf = [string]$c.InfFilename
            $isFallbackDriver = $false
            if ($drvInf -match '(?i)basicdisplay|^display\.inf') { $isFallbackDriver = $true }
            elseif ($drvVersion -match '^10\.0\.' -and $drvProvider -match '(?i)^microsoft$') { $isFallbackDriver = $true }
            $kind = if ($isVirtual) { 'Virtual display adapter' } elseif ($vendor -ne 'Unknown') { 'Physical/vendor adapter (compute capability not yet verified)' } else { 'Unclassified display adapter' }
            $drvFixHint = ''
            if (-not $isVirtual -and $isFallbackDriver -and $vendor -ne 'Unknown') {
                $installHint = switch ($vendor) { 'NVIDIA' { 'install the NVIDIA driver from nvidia.com (Game Ready or Studio)' } 'AMD' { 'install the AMD driver from amd.com' } 'Intel' { 'install the driver from intel.com (the Windows Update driver often lacks GPU compute)' } default { 'install the vendor driver' } }
                $drvFixHint = switch ($vendor) { 'NVIDIA' { 'nvidia.com (Game Ready or Studio driver)' } 'AMD' { 'amd.com' } 'Intel' { 'intel.com' } default { "the $vendor website" } }
                $kind = "!! WINDOWS BASIC DISPLAY DRIVER - NOT YOUR $vendor DRIVER !!  No GPU compute, badly optimized. Sootglass cannot generate on this card until you $installHint. Windows only installs this fallback so the desktop works."
            } elseif (-not $isVirtual -and $vendor -ne 'Unknown' -and ($drvProvider -or $drvVersion)) {
                $drvLabel = if ($drvProvider) { "$drvProvider $drvVersion" } else { $drvVersion }
                $kind = "$vendor adapter (driver: $drvLabel)"
            }
            $backend = switch ($vendor) { 'NVIDIA' { 'CUDA' } 'AMD' { 'HIP/ROCm or Vulkan' } 'Intel' { 'SYCL or Vulkan' } default { 'Manual check required' } }
            if (-not $isVirtual -and $isFallbackDriver) { $backend = 'Install the vendor driver first' }
            $items += [pscustomobject]@{ Name=$name; Vendor=$vendor; Type=$kind; SuggestedBackend=$backend; PNPDeviceID=$pnp; IsVirtual=$isVirtual; DriverProvider=$drvProvider; DriverVersion=$drvVersion; FallbackDriver=$isFallbackDriver; DriverFixHint=$drvFixHint }
        }
    } catch { Write-Warning "Windows adapter query failed: $($_.Exception.Message)" }

    # nvidia-smi is a stronger signal that an NVIDIA compute driver is available.
    $nvidiaSmi = Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
    if (-not $nvidiaSmi) {
        $candidates = @("$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe", "$env:WINDIR\System32\nvidia-smi.exe")
        foreach ($candidate in $candidates) { if (Test-Path -LiteralPath $candidate) { $nvidiaSmi = Get-Item -LiteralPath $candidate; break } }
    }
    $nvidiaCompute = $false
    if ($nvidiaSmi) {
        # v0.3.53: a missing nvidia-smi never reaches this code (guarded
        # above), so an exception here is unexpected - log it instead of
        # silently treating the compute driver as absent. The probe itself
        # now has a 4 s kill-timeout (a hung driver must not freeze the
        # setup dialog).
        try {
            $smiPath = if ($nvidiaSmi.PSObject.Properties.Name -contains 'Source' -and $nvidiaSmi.Source) { $nvidiaSmi.Source } elseif ($nvidiaSmi.PSObject.Properties.Name -contains 'FullName') { $nvidiaSmi.FullName } else { $null }
            if ($smiPath) { $smiProbe = Start-SgSmiCapture $smiPath '-L' 4000; if ($smiProbe.ExitCode -eq 0) { $nvidiaCompute = $true } }
        } catch { try { [void](Write-SgErrorLog 'nvidia-smi compute probe failed unexpectedly' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
    }
    foreach ($item in $items) {
        if ($item.Vendor -eq 'NVIDIA' -and -not $item.IsVirtual) {
            if ($nvidiaCompute) {
                # Decode the WDDM version to NVIDIA's own numbering: the LAST
                # FIVE digits of the whole string, 32.0.16.2140 -> 62140 = 621.40.
                $nvd = ([string]$item.DriverVersion -replace '\D','')
                if ($nvd.Length -ge 5) { $five = $nvd.Substring($nvd.Length-5); $nvd = $five.Substring(0,3).TrimStart('0') + '.' + $five.Substring(3) } else { $nvd = '' }
                $item.Type = "NVIDIA adapter (nvidia-smi compute driver detected$(if($nvd){"; driver: NVIDIA $nvd"}))"; $item.SuggestedBackend = 'CUDA (verify engine build)'
            }
            elseif ($item.FallbackDriver) { $item.SuggestedBackend = 'Install the NVIDIA driver first' }
            else { $item.Type = "NVIDIA display adapter (compute driver not verified$(if($item.DriverVersion){'; driver: ' + $item.DriverVersion}))"; $item.SuggestedBackend = 'CUDA only if driver/engine support it' }
        }
    }
    # Return each adapter object through the pipeline. The unary comma here would
    # wrap the whole collection in one nested array and display System.Object[].
    return $items
}

# --- v0.2.4: the GPU header without freezing the UI -------------------------
# The adapter scan (Get-CimInstance, ~120 ms) used to run on the UI thread
# right after the window appeared, so Sootglass froze for a moment exactly when
# the user starts to work. It now runs on a BACKGROUND runspace: the header
# shows the CACHED card name instantly and the live scan replaces it when it
# lands. The setup dialog still runs its own full scan (with the nvidia-smi
# compute probe) when the user asks for it.
$script:GpuScanStarted = $false
$script:GpuScanConsumed = $false
$script:GpuScanItems = @()
$script:GpuScanJob = $null
$script:GpuScanRunner = $null
$script:GpuScanDone = $false

function Get-SgGpuCacheFile { return (Join-Path $script:ConfigDir 'gpu-cache.json') }
function Get-SgCachedGpuName {
    # The card name of the last successful scan ('' when there is none).
    try {
        $f = Get-SgGpuCacheFile
        if (Test-Path -LiteralPath $f) {
            $d = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
            if ($d -and $d.PSObject.Properties.Name -contains 'Name' -and [string]$d.Name) { return [string]$d.Name }
        }
    } catch {}
    return ''
}
function Save-SgCachedGpuName([string]$Name) {
    if (-not $Name) { return }
    try {
        if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null }
        $o = [ordered]@{ Name = $Name; SavedAt = (Get-Date).ToString('s') }
        [System.IO.File]::WriteAllText((Get-SgGpuCacheFile), ($o | ConvertTo-Json -Compress))
    } catch {}
}
function Start-SgGpuScan {
    # Starts the adapter scan on a background runspace. The scan script is
    # self-contained (a separate runspace cannot call the app's functions)
    # and returns the same fields as the adapter inventory helper.
    if ($script:GpuScanStarted) { return }
    $script:GpuScanStarted = $true
    try {
        $code = @'
$out = @()
try {
    foreach ($c in @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)) {
        $name = [string]$c.Name; $pnp = [string]$c.PNPDeviceID; $desc = [string]$c.Description
        $hay = "$name $desc $pnp"
        $vendor = 'Unknown'
        if ($hay -match '(?i)VEN_10DE|NVIDIA|GeForce|Quadro|Tesla') { $vendor = 'NVIDIA' }
        elseif ($hay -match '(?i)VEN_1002|VEN_1022|AMD|Radeon') { $vendor = 'AMD' }
        elseif ($hay -match '(?i)VEN_8086|Intel') { $vendor = 'Intel' }
        $isVirtual = ($hay -match '(?i)virtual|indirect display|remote display|parsec|spacedesk|usb display|displaylink|mirage|idd')
        $kind = if ($isVirtual) { 'Virtual display adapter' } elseif ($vendor -ne 'Unknown') { 'Physical/vendor adapter (compute capability not yet verified)' } else { 'Unclassified display adapter' }
        $backend = switch ($vendor) { 'NVIDIA' { 'CUDA' } 'AMD' { 'HIP/ROCm or Vulkan' } 'Intel' { 'SYCL or Vulkan' } default { 'Manual check required' } }
        $out += [pscustomobject]@{ Name=$name; Vendor=$vendor; Type=$kind; SuggestedBackend=$backend; PNPDeviceID=$pnp; IsVirtual=$isVirtual }
    }
} catch {}
$out
'@
        $script:GpuScanRunner = [powershell]::Create()
        [void]$script:GpuScanRunner.AddScript($code)
        $script:GpuScanJob = $script:GpuScanRunner.BeginInvoke()
    } catch {
        $script:GpuScanJob = $null
        $script:GpuScanRunner = $null
    }
}
function Get-SgGpuScanResult {
    # $null = the scan is still running. An array = the adapters (empty when
    # the scan failed - the caller then falls back to the slow path).
    if (-not $script:GpuScanStarted) { return $null }
    if ($script:GpuScanConsumed) { return $script:GpuScanItems }
    if ($null -eq $script:GpuScanJob) { $script:GpuScanConsumed = $true; $script:GpuScanItems = @(); return $script:GpuScanItems }
    try {
        if (-not $script:GpuScanJob.IsCompleted) { return $null }
        $items = @($script:GpuScanRunner.EndInvoke($script:GpuScanJob))
        try { $script:GpuScanRunner.Dispose() } catch {}
        $script:GpuScanRunner = $null
        $script:GpuScanJob = $null
        $script:GpuScanConsumed = $true
        $script:GpuScanItems = @($items)
        return $script:GpuScanItems
    } catch {
        $script:GpuScanConsumed = $true
        $script:GpuScanItems = @()
        return $script:GpuScanItems
    }
}

function Set-SgInventory($items) { $script:Inventory = @($items) }
function Set-SgGpuScanDone { $script:GpuScanDone = $true }
# v0.3.50: on 'automatic', do not blindly trust the engine's device 0.
# CUDA sorts fastest-first so a dGPU usually wins, but a driver update or
# CUDA_DEVICE_ORDER=PCI_BUS_ID in the environment can hand device 0 to an
# iGPU. Resolve the biggest-VRAM physical NVIDIA card once via nvidia-smi
# and pin it by UUID (UUID is immune to enumeration order). Failure or no
# nvidia-smi = no pin, the engine keeps its own default. The resolved card
# name is cached too, so the header subtitle can show what 'automatic'
# actually picked.
# DEFINED AT TOP LEVEL ON PURPOSE: the generator header reads it while the
# window is being built - a definition nested LATER inside the generator
# function was not yet created at that point (the header then silently
# fell back and the picked card never showed).
function Get-SgFastestCuda {
    if ($script:SgFastestCudaCached) { return $script:SgFastestCudaCached }
    # v0.3.53: a machine without nvidia-smi must not re-probe on EVERY call -
    # remember that the probe already ran and failed.
    if ($script:SgFastestCudaProbed) { return $null }
    $script:SgFastestCudaProbed = $true
    $best = $null
    try {
        # v0.3.53: bounded probe (4 s) - this ran on the UI thread at startup
        # and before every engine start with NO timeout.
        $smiPath3 = (Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue).Source
        if (-not $smiPath3) { foreach ($smiCand3 in @("$env:WINDIR\System32\nvidia-smi.exe", "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe")) { if (Test-Path -LiteralPath $smiCand3) { $smiPath3 = $smiCand3; break } } }
        $out = @()
        if ($smiPath3) { $smiProbe3 = Start-SgSmiCapture $smiPath3 '--query-gpu=uuid,memory.total,name --format=csv,noheader' 4000; $out = @(($smiProbe3.Text -split "`r?`n") | Where-Object { $_.Trim() }) }
        foreach ($line in $out) {
            $parts = [string]$line -split ','
            if ($parts.Count -ge 3) {
                $mem = 0
                if ([int]::TryParse(([string]$parts[1] -replace '[^0-9]',''), [ref]$mem) -and ($null -eq $best -or $mem -gt $best.Mem)) {
                    # v0.3.53: the GPU NAME can contain commas - re-join the
                    # tail fields instead of truncating at the first comma.
                    $nm = ((@($parts) | Select-Object -Skip 2) -join ',').Trim()
                    $best = [pscustomobject]@{ Uuid = ([string]$parts[0]).Trim(); Mem = $mem; Name = $nm }
                }
            }
        }
    } catch {}
    $script:SgFastestCudaCached = $best
    return $script:SgFastestCudaCached
}

function Get-BackendRecommendation([object[]]$inventory) {
    # v0.3.53: a card on the Microsoft FALLBACK driver has NO compute - it
    # must not drive a CUDA/HIP/SYCL recommendation (that contradicted the
    # dialog's own amber fallback-driver row for the same card).
    $physical = @($inventory | Where-Object { -not $_.IsVirtual -and -not ([bool]($_.PSObject.Properties['FallbackDriver'] -and $_.FallbackDriver)) })
    $n = @($physical | Where-Object Vendor -eq 'NVIDIA').Count
    $a = @($physical | Where-Object Vendor -eq 'AMD').Count
    $i = @($physical | Where-Object Vendor -eq 'Intel').Count
    if ($n -gt 0) { return 'CUDA' }
    if ($a -gt 0) { return 'Vulkan' }
    if ($i -gt 0) { return 'Vulkan' }
    return 'CPU'
}

Load-Settings

# v0.3.54 (audit B-9): the abandoned download-resume sweep used to live inside the
# live-preview generation block - with preview off, orphan *.download.part* files
# (potentially many GB) were never removed. Run it at true startup: anything older
# than 3 days goes (young parts survive so a crash right before can resume).
try {
$sgModelsDir=[System.IO.Path]::Combine($script:AppRoot,'models')
if([string]::IsNullOrEmpty($script:AppRoot)){ $sgModelsDir=[System.IO.Path]::Combine((Split-Path -Parent $PSCommandPath),'models') }
foreach($orphan in @(Get-ChildItem $sgModelsDir -Filter '*.download.part*' -File -ErrorAction SilentlyContinue)){
    try { if(((Get-Date)-$orphan.LastWriteTime).TotalDays -gt 3){ Remove-Item -LiteralPath $orphan.FullName -Force -ErrorAction SilentlyContinue } } catch {}
}
} catch {}
$script:Inventory = @()
$script:RecommendedBackend = ''

# ---- HARDWARE SETUP DIALOG (built on demand) ---------------------------------
# v0.2.3: the setup form (and the GPU scan it needs) used to be built on EVERY
# launch, even though it is only shown on the first run or when Hardware / Setup
# is opened. Building it cost ~240 ms + a 155 ms adapter scan of startup time.
# It is now a function that is called only when the dialog is really needed.
function Show-SgSetupDialog {
$script:Inventory = @(Get-GpuInventory)
$script:RecommendedBackend = Get-BackendRecommendation $script:Inventory

$form = New-Object System.Windows.Forms.Form
$form.Text = "Sootglass Studio v$($script:AppVersion) | Hardware Setup"
# v0.3.50: compacted from 884x680 - same content, tighter rows, and it still
# fits a 1366x768 laptop work area with room to spare.
# The engine-executable row only appears when the saved engine file is
# MISSING - normally it is found beside the app, so the window is smaller.
# v0.3.50: the engine row is GONE from the dialog - a user with a missing
# engine has nothing to browse for (the downloader fetches it), and a user
# with the engine has no reason to see it. The controls still exist in
# memory: the engine path lives in the settings and the downloader writes it.
$sgFootY = 468
$sgFormH = 514
$form.ClientSize = New-Object System.Drawing.Size(760,$sgFormH)
# Keep the four footer actions and selection rows clear at the minimum size.
$form.MinimumSize = $form.Size
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::FromArgb(18,22,31)
$form.ForeColor = [System.Drawing.Color]::FromArgb(230,236,245)
$form.Font = New-Object System.Drawing.Font('Segoe UI',9)

$header = New-Object System.Windows.Forms.Panel
$header.Dock='Top'; $header.Height=76; $header.BackColor=[System.Drawing.Color]::FromArgb(25,32,45)
$form.Controls.Add($header)
$title = New-Object System.Windows.Forms.Label
$title.Text="Sootglass  /  IMAGE STUDIO  v$($script:AppVersion)"; $title.Font=New-Object System.Drawing.Font('Segoe UI Semibold',17,[System.Drawing.FontStyle]::Bold)
$title.AutoSize=$true; $title.Location=New-Object System.Drawing.Point(22,12); $header.Controls.Add($title)
$sub = New-Object System.Windows.Forms.Label
$sub.Text='PORTABLE HARDWARE CONFIGURATION'; $sub.ForeColor=[System.Drawing.Color]::FromArgb(142,158,181)
$sub.AutoSize=$true; $sub.Location=New-Object System.Drawing.Point(25,([Math]::Max(47,$title.Bottom+4))); $header.Controls.Add($sub)
$header.Height=[Math]::Max(76,$sub.Bottom+14)

$intro = New-Object System.Windows.Forms.Label
$intro.Text='Detected adapters are listed below. Virtual display adapters remain visible, but are not treated as compute GPUs.'
$intro.Location=New-Object System.Drawing.Point(24,88); $intro.Size=New-Object System.Drawing.Size(712,34); $intro.ForeColor=[System.Drawing.Color]::FromArgb(190,202,219)
$form.Controls.Add($intro)

$grid = New-Object System.Windows.Forms.DataGridView
# 224 px tall: 4+ rows visible (more with plain names), so a machine with two
# physical adapters plus virtual display drivers (3+ rows) never gets a scrollbar.
$grid.Location=New-Object System.Drawing.Point(24,124); $grid.Size=New-Object System.Drawing.Size(712,224)
$grid.Anchor='Top,Left,Right'; $grid.ReadOnly=$true; $grid.AllowUserToAddRows=$false; $grid.AllowUserToDeleteRows=$false
$grid.AutoSizeColumnsMode='Fill'; $grid.RowHeadersVisible=$false; $grid.BackgroundColor=[System.Drawing.Color]::FromArgb(24,30,42)
$grid.BorderStyle='None'; $grid.EnableHeadersVisualStyles=$false; $grid.ColumnHeadersDefaultCellStyle.BackColor=[System.Drawing.Color]::FromArgb(38,48,65)
$grid.ColumnHeadersDefaultCellStyle.ForeColor=[System.Drawing.Color]::White; $grid.DefaultCellStyle.BackColor=[System.Drawing.Color]::FromArgb(24,30,42)
$grid.DefaultCellStyle.ForeColor=[System.Drawing.Color]::FromArgb(225,232,242)
# v0.3.50: the adapter list is INFORMATION ONLY - nothing in it is changeable.
# It used to auto-select the first row (the virtual adapter sat highlighted)
# and every cell and header was clickable for no reason. Full-row select with
# the selection colors identical to the normal ones makes clicks a no-op.
$grid.SelectionMode='FullRowSelect'; $grid.MultiSelect=$false
$grid.DefaultCellStyle.SelectionBackColor=$grid.DefaultCellStyle.BackColor
$grid.DefaultCellStyle.SelectionForeColor=$grid.DefaultCellStyle.ForeColor
[void]$grid.Columns.Add('Name','Adapter'); [void]$grid.Columns.Add('Vendor','Vendor'); [void]$grid.Columns.Add('Type','Classification'); [void]$grid.Columns.Add('SuggestedBackend','Backend hint')
foreach ($c in @('Name','Vendor','Type','SuggestedBackend')) { $grid.Columns[$c].SortMode='NotSortable' }
foreach ($g in $script:Inventory) {
    $rowIdx = $grid.Rows.Add($g.Name,$g.Vendor,$g.Type,$g.SuggestedBackend)
    # v0.3.50: fallback-driver rows look like a REAL warning - amber background,
    # bright yellow text and a warning triangle, so it cannot be scrolled past.
    if ($g.PSObject.Properties.Name -contains 'FallbackDriver' -and $g.FallbackDriver) {
        $warn = [System.Drawing.Color]::FromArgb(122,86,20); $warnText = [System.Drawing.Color]::FromArgb(255,214,102)
        $grid.Rows[$rowIdx].DefaultCellStyle.BackColor = $warn
        $grid.Rows[$rowIdx].DefaultCellStyle.SelectionBackColor = $warn
        $grid.Rows[$rowIdx].DefaultCellStyle.ForeColor = $warnText
        $grid.Rows[$rowIdx].DefaultCellStyle.SelectionForeColor = $warnText
        $grid.Rows[$rowIdx].Cells[2].Value = ([string][char]0x26A0 + [char]0xFE0F + ' ' + $g.Type)
    }
}
if ($script:Inventory.Count -eq 0) { [void]$grid.Rows.Add('No display adapters returned by Windows','Unknown','Not detected','CPU / manual check') }
$grid.ClearSelection()
# v0.3.50: a card on the Microsoft fallback driver cannot generate AT ALL and
# users overlook one row in a grid - say it with a popup, every time setup
# opens while the machine is in this state (it disappears once the real
# driver is installed, because the scan no longer reports a fallback card).
$sgFallbackCard = @($script:Inventory | Where-Object { -not $_.IsVirtual -and $_.PSObject.Properties.Name -contains 'FallbackDriver' -and $_.FallbackDriver }) | Select-Object -First 1
if ($sgFallbackCard) {
    [System.Windows.Forms.MessageBox]::Show(("Windows is using its OWN basic display driver for your graphics card:`r`n`r`n    " + $sgFallbackCard.Name + "`r`n`r`nThis driver cannot run Sootglass - it has no GPU compute, and it is badly optimized for everything else too. It is only a fallback Windows installs when the vendor driver is missing.`r`n`r`nFix: install the driver for your card from " + $sgFallbackCard.DriverFixHint + ", restart Windows, and start Sootglass again."),'Graphics driver needs attention',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
}
$form.Controls.Add($grid)

$recommend = New-Object System.Windows.Forms.Label
$recommend.Location=New-Object System.Drawing.Point(24,356); $recommend.Size=New-Object System.Drawing.Size(712,30); $recommend.Anchor='Top,Left,Right'
$recommend.Font=New-Object System.Drawing.Font('Segoe UI Semibold',10,[System.Drawing.FontStyle]::Bold)
$recommend.Text="Recommended starting backend: $($script:RecommendedBackend)  (based on non-virtual adapter vendor only)"
$form.Controls.Add($recommend)

$backendLabel=New-Object System.Windows.Forms.Label; $backendLabel.Text='Generation backend:'; $backendLabel.Location=New-Object System.Drawing.Point(24,394); $backendLabel.AutoSize=$true; $form.Controls.Add($backendLabel)
$backend=New-Object System.Windows.Forms.ComboBox
$backend.DropDownStyle=[System.Windows.Forms.ComboBoxStyle]::DropDownList
$backend.Location=New-Object System.Drawing.Point(330,390)
$backend.Size=New-Object System.Drawing.Size(406,30)
$backend.Anchor='Top,Left,Right'; $backend.AccessibleName='Generation backend'; $backend.AccessibleDescription='Override the recommended backend to match your engine build.'; $backend.TabIndex=1
$backend.DropDownWidth=285
$backend.IntegralHeight=$true
# Add entries individually: this avoids AddRange overload/coercion issues in some PS 5.1 hosts.
# v0.3.50: index 0 is ALWAYS the automatic entry; its text names the resolved
# backend so the user can see what Auto picks without saving anything.
$backendChoices = @('CUDA (NVIDIA)','Vulkan','HIP/ROCm (AMD)','SYCL (Intel)','CPU only','Manual / virtual GPU')
$autoLabel = "Auto (recommended - $($script:RecommendedBackend))"
[void]$backend.Items.Add([string]$autoLabel)
foreach ($choice in $backendChoices) { [void]$backend.Items.Add([string]$choice) }
$existing = [string]$script:Settings.Backend
$selected = switch -Regex ($existing) { '^CUDA' {'CUDA (NVIDIA)';break} '^Vulkan$' {'Vulkan';break} '^HIP' {'HIP/ROCm (AMD)';break} '^SYCL' {'SYCL (Intel)';break} '^CPU' {'CPU only';break} '^Manual' {'Manual / virtual GPU';break} default {'AUTO'} }
$backend.SelectedIndex = if ($selected -eq 'AUTO') { 0 } else { [Math]::Max(0, $backend.Items.IndexOf($selected)) }
# Add the selector to the form (previous build populated it but never displayed it).
$form.Controls.Add($backend); Set-SgComboTheme $backend

# Multi-GPU support: let the user pick a physical card. Virtual display adapters
# are never offered as generation hardware.
$gpuLabel=New-Object System.Windows.Forms.Label; $gpuLabel.Text='Generation GPU:'; $gpuLabel.Location=New-Object System.Drawing.Point(24,432); $gpuLabel.AutoSize=$true; $form.Controls.Add($gpuLabel)
$gpu=New-Object System.Windows.Forms.ComboBox
$gpu.DropDownStyle=[System.Windows.Forms.ComboBoxStyle]::DropDownList
$gpu.Location=New-Object System.Drawing.Point(330,428)
$gpu.Size=New-Object System.Drawing.Size(406,30)
$gpu.Anchor='Top,Left,Right'; $gpu.AccessibleName='Generation GPU'; $gpu.TabIndex=2
$gpu.DropDownWidth=320
$gpu.IntegralHeight=$true
# v0.3.50: the automatic entry names the card auto resolves to (same choice
# the generator header shows), so 'automatic' is never a mystery in setup.
# The save path keys explicit picks on '^N:' so richer text here is safe.
$sgAutoSetup = Get-SgFastestCuda
$sgAutoSetupText = 'All compatible GPUs (automatic)'
if ($sgAutoSetup) { $n = [string]$sgAutoSetup.Name; if ($n.Length -gt 40) { $n = $n.Substring(0,39).TrimEnd() + [char]0x2026 }; $sgAutoSetupText = 'All compatible GPUs (automatic - ' + $n + ')' }
[void]$gpu.Items.Add($sgAutoSetupText)
$physGpuCount=0
foreach($g in $script:Inventory){ if(-not $g.IsVirtual){ [void]$gpu.Items.Add(('{0}: {1}' -f $physGpuCount,$g.Name)); $physGpuCount++ } }
$savedGpu=-1; if($script:Settings.Contains('PreferredGpuIndex')){ try { $savedGpu=[int]$script:Settings.PreferredGpuIndex } catch { $savedGpu=-1 } }
$gpuSelectedIndex=0
for($gi=0;$gi -lt $gpu.Items.Count;$gi++){ if($savedGpu -ge 0 -and ([string]$gpu.Items[$gi]) -match ('^'+$savedGpu+'\s*:')){ $gpuSelectedIndex=$gi;break} }
$gpu.SelectedIndex=$gpuSelectedIndex
$form.Controls.Add($gpu); Set-SgComboTheme $gpu

$engineLabel=New-Object System.Windows.Forms.Label; $engineLabel.Text='Engine executable:'; $engineLabel.Location=New-Object System.Drawing.Point(24,470); $engineLabel.AutoSize=$true
$engine=New-Object System.Windows.Forms.TextBox; $engine.Location=New-Object System.Drawing.Point(145,466); $engine.Size=New-Object System.Drawing.Size(469,26); $engine.Anchor='Top,Left,Right'; $engine.Text=[string]$script:Settings.EnginePath
$browse=New-Object System.Windows.Forms.Button; $browse.Text='Browse...'; $browse.Location=New-Object System.Drawing.Point(622,462); $browse.Size=New-Object System.Drawing.Size(114,30); $browse.Anchor='Top,Right'
$browse.Add_Click({
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Filter = 'Sootglass engine (sd-cli.exe)|sd-cli.exe|Executable files (*.exe)|*.exe|All files (*.*)|*.*'
    $d.Title = 'Select the Sootglass engine executable'
    $d.CheckFileExists = $true
    $d.CheckPathExists = $true
    $d.RestoreDirectory = $true

    # Start browsing beside the currently suggested/selected engine path.
    # If that folder is unavailable, fall back to this portable install's bin folder.
    # Relative stored paths are anchored to the Sootglass folder, not to wherever
    # the process happens to be running from.
    $suggestedPath = [Environment]::ExpandEnvironmentVariables(([string]$engine.Text).Trim().Trim('"'))
    if ($suggestedPath -and -not [System.IO.Path]::IsPathRooted($suggestedPath)) { $suggestedPath = Get-AbsoluteAppPath $suggestedPath }
    $startFolder = $null
    $suggestedName = 'sd-cli.exe'
    if ($suggestedPath) {
        if (Test-Path -LiteralPath $suggestedPath -PathType Container) {
            $startFolder = (Resolve-Path -LiteralPath $suggestedPath).Path
        } else {
            $suggestedParent = Split-Path -Parent $suggestedPath
            if ($suggestedParent -and (Test-Path -LiteralPath $suggestedParent -PathType Container)) {
                $startFolder = (Resolve-Path -LiteralPath $suggestedParent).Path
            }
            $leaf = Split-Path -Leaf $suggestedPath
            if ($leaf) { $suggestedName = $leaf }
        }
    }
    if (-not $startFolder) {
        $binFolder = Join-Path $script:AppRoot 'bin'
        if (Test-Path -LiteralPath $binFolder -PathType Container) {
            $startFolder = (Resolve-Path -LiteralPath $binFolder).Path
        } else {
            $startFolder = $script:AppRoot
        }
    }
    $d.InitialDirectory = $startFolder
    $d.FileName = $suggestedName

    if ($d.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        $engine.Text = $d.FileName
    }
    $d.Dispose()
})

$refresh=New-Object System.Windows.Forms.Button; $refresh.Text='Rescan hardware'; $refresh.Location=New-Object System.Drawing.Point(24,$sgFootY); $refresh.Size=New-Object System.Drawing.Size(130,32); $refresh.Anchor='Bottom,Left'; $form.Controls.Add($refresh)
# v0.3.50: on a first run 'Set / reset' is confusing - nothing is set yet.
# The label reflects the state: 'Set history code' when none exists,
# 'Change / remove history code' once one is configured.
$setupHistoryCode=New-Object System.Windows.Forms.Button; $setupHistoryCode.Text= if ($script:HistoryPasswordVerifier) { 'Change / reset history code' } else { 'Set history code (optional)' }; $setupHistoryCode.Location=New-Object System.Drawing.Point(350,$sgFootY); $setupHistoryCode.Size=New-Object System.Drawing.Size(210,32); $setupHistoryCode.Anchor='Bottom,Left'; $form.Controls.Add($setupHistoryCode)
# v0.3.50: state-aware - with no code set there is NOTHING to reset, so the
# scary 'clears the saved prompt history' warning is skipped and the code
# dialog opens directly. With a code set, the real reset flow (with warning)
# still runs.
$setupHistoryCode.Add_Click({
    if ($script:HistoryPasswordVerifier) {
        if(Reset-SgHistoryPassword $form){[System.Windows.Forms.MessageBox]::Show('New history code saved. The old history was discarded; future prompts are encrypted with the new code.','History code',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null}
    } else {
        $sgNewCode = Get-SgHistoryPassphrase $true 'history' $form
        if (-not $sgNewCode) {
            # v0.3.50: cancel is a decision too - never nag again for this.
            $script:Settings.HistoryPromptAsked = $true
            try { Save-Settings } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
        }
        if ($sgNewCode) {
            $script:HistoryPassphrase = $sgNewCode
            $script:HistoryPasswordVerifier = Protect-SgPayload 'Sootglass-HISTORY-PASSWORD-CHECK-V1' $sgNewCode
            $script:HistoryLocked = $false
            $script:LockedHistoryEnvelope = $null
            $script:HistoryEnabled = $true
            $script:HistoryPlaintextEnabled = $false
            $script:SgKdfCache.Clear()
            $script:Settings.PromptHistory = @()
            # v0.3.50: ALWAYS confirm - silent success feels broken. The text
            # matches reality: on a fresh setup there is no history yet, only
            # future prompts to encrypt.
            if (Save-Settings) {
                $sgHistCount = @($script:Settings.PromptHistory).Count
                $sgHistMsg = if ($sgHistCount -gt 0) { "History code saved. Your $sgHistCount recent prompt(s) are encrypted with it in settings.json." } else { 'History code saved. Your future prompts will be encrypted with it.' }
                [System.Windows.Forms.MessageBox]::Show($sgHistMsg,'History code',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            }
        }
    }
})
$test=New-Object System.Windows.Forms.Button; $test.Text='Check backend support'; $test.Location=New-Object System.Drawing.Point(166,$sgFootY); $test.Size=New-Object System.Drawing.Size(170,32); $test.Anchor='Bottom,Left'; $form.Controls.Add($test)
$save=New-Object System.Windows.Forms.Button; $save.Text='Save setup'; $save.Location=New-Object System.Drawing.Point(596,$sgFootY); $save.Size=New-Object System.Drawing.Size(140,32)
# v0.3.46 tooltip audit: setup controls.
$stip=New-Object System.Windows.Forms.ToolTip; $stip.AutoPopDelay=300000; $stip.InitialDelay=300; Add-SgTipDispose $stip $engine
$stip.SetToolTip($engine,'Path to the engine executable (sd-cli.exe).')
$stip.SetToolTip($browse,'Browse for the engine executable.')
$stip.SetToolTip($setupHistoryCode,'Set or change the code that encrypts your saved prompts.'+"`r`n"+'Changing or resetting the code DELETES the saved prompt list.')
$stip.SetToolTip($refresh,'Re-scan the hardware (GPUs, VRAM, backend support).')
$stip.SetToolTip($test,'Run a quick engine capability test on the selected backend.')
$stip.SetToolTip($save,'Save the hardware setup and continue.'); $save.Anchor='Bottom,Right'; $save.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $save.ForeColor=[System.Drawing.Color]::White; $save.FlatStyle='Flat'; $form.Controls.Add($save)
$stip.SetToolTip($backend,'Generation backend: CUDA (NVIDIA), ROCm (AMD), Vulkan or CPU.'+"`r`n"+'Auto picks the fastest one your hardware supports.'+"`r`n"+'Note: adapter names cannot prove support - the sd-cli.exe build must match the backend.')
$stip.SetToolTip($gpu,'Which GPU renders the images (matters when you have more than one).')
# v0.3.50: Rescan used to just tell the user to close and reopen the app by
# hand. Now it does it FOR them: this instance exits and a fresh one starts
# straight back into Hardware / Setup, which scans on every launch.
$refresh.Add_Click({
    $script:SgSetupRescanRequested = $true
    $form.Close()
})
$test.Add_Click({
    $choice = [string]$backend.SelectedItem
    # v0.3.50: on a fresh install there is NO engine yet - the old flow tried
    # to start it anyway and reported 'FAILED TO START ENGINE'. Say it plainly
    # instead: the engine arrives with the first-start download; check after.
    if (-not (Test-Path -LiteralPath (Get-AbsoluteAppPath ([string]$engine.Text)) -PathType Leaf)) {
        [System.Windows.Forms.MessageBox]::Show("The engine (sd-cli.exe) is not on this machine yet, so there is nothing to check.`r`n`r`nAfter you save, Sootglass offers to download the engine - once it is here, 'Check backend support' verifies it.`r`n`r`nBackend selected for now: $choice",'Engine not installed yet',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return
    }
    # Resolve the automatic choice immediately to the backend detected from hardware.
    # (v0.3.50: the auto entry is always index 0, whatever its label says.)
    if ($backend.SelectedIndex -eq 0) {
        $choice = switch ([string]$script:RecommendedBackend) {
            'CUDA' { 'CUDA (NVIDIA)' }
            'Vulkan' { 'Vulkan' }
            'CPU' { 'CPU only' }
            default { 'CPU only' }
        }
    }
    # Relative engine paths must be anchored to the Sootglass folder, NOT to the
    # process working directory: Sootglass can be started with any working
    # directory (launcher chain, terminal, shortcut) - the generation paths
    # are already anchored this way, and this check used to fail with
    # 'engine executable was not found' purely because of WHERE Sootglass was
    # started from (live-reproduced).
    $enginePath = Get-AbsoluteAppPath ($engine.Text.Trim())
    $storedBackend = [string]$script:Settings.Backend
    $mappedChoice = switch ($choice) { 'CUDA (NVIDIA)' {'CUDA'} 'HIP/ROCm (AMD)' {'HIP/ROCm'} 'SYCL (Intel)' {'SYCL'} 'CPU only' {'CPU'} 'Manual / virtual GPU' {'Manual'} default {$choice} }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("Selected backend: $mappedChoice")
    if ($mappedChoice -ne $storedBackend) { $lines.Add('Setting status: NOT SAVED YET - click Save setup to store this selection.') }
    else { $lines.Add('Setting status: SAVED selection matches.') }
    if (-not (Test-Path -LiteralPath $enginePath -PathType Leaf)) {
        $lines.Add('')
        $lines.Add('RESULT: FAILED - engine executable was not found.')
        $lines.Add("Path checked: $enginePath")
        $lines.Add('Use Browse to select the correct sd-cli.exe, then run this check again.')
        [System.Windows.Forms.MessageBox]::Show(($lines -join "`r`n"),'Backend check - FAILED',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return
    }
    $lines.Add("Engine file: $enginePath")
    $lines.Add('')
    $lines.Add('CHECK TYPE: Command-line startup only. This does NOT run a GPU test or generate an image.')
    $lines.Add('Running sd-cli.exe --help...')
    $status = 'INCONCLUSIVE'
    $icon = [System.Windows.Forms.MessageBoxIcon]::Warning
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $enginePath
        $psi.Arguments = '--help'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(15000)) {
            try { $proc.Kill() } catch {}
            $lines.Add('RESULT: INCONCLUSIVE - the engine did not finish its help command within 15 seconds.')
            $lines.Add('This does not tell us whether the selected backend is supported.')
        } else {
            $output = [string]$stdoutTask.Result + "`n" + [string]$stderrTask.Result
            $lines.Add("Help command exit code: $($proc.ExitCode)")
            $pattern = switch ($mappedChoice) {
                'CUDA' { '(?i)CUDA|GGML_CUDA|ggml_cuda' }
                'Vulkan' { '(?i)Vulkan|GGML_VULKAN|ggml_vulkan' }
                'HIP/ROCm' { '(?i)HIP|ROCm|GGML_HIP|ggml_hip' }
                'SYCL' { '(?i)SYCL|GGML_SYCL|ggml_sycl' }
                'CPU' { '(?i)CPU|GGML_CPU|ggml_cpu' }
                default { $null }
            }
            if ($mappedChoice -eq 'Manual') {
                $lines.Add('RESULT: ENGINE STARTED, BACKEND NOT VERIFIED.')
                $lines.Add('Manual mode needs a real generation test.')
            } elseif ($pattern -and $output -match $pattern) {
                $status = 'MENTIONED'
                $lines.Add("RESULT: $mappedChoice IS MENTIONED IN THE ENGINE HELP TEXT.")
                $lines.Add('Meaning: there is a positive clue that this build may include the backend.')
                $lines.Add('It is NOT confirmation that the backend initializes or that your GPU can render with it.')
            } else {
                $lines.Add("RESULT: NO $($mappedChoice.ToUpperInvariant()) SUPPORT CLUE FOUND.")
                $lines.Add('Meaning: this check could not verify support. It is NOT proof that the backend is unsupported; some builds do not list compiled backends in --help.')
            }
            if ($proc.ExitCode -ne 0) {
                $lines.Add("Additional warning: --help returned exit code $($proc.ExitCode). Review the engine build if it did not print normal help text.")
                if ($status -eq 'INCONCLUSIVE') { $lines.Add('RESULT: ENGINE HELP COMMAND RETURNED AN ERROR - BACKEND SUPPORT UNKNOWN.') }
            }
        }
        $proc.Dispose()
    } catch {
        $lines.Add("RESULT: FAILED TO START ENGINE - $($_.Exception.Message)")
        $lines.Add('Backend support is unknown.')
    }
    $lines.Add('')
    $lines.Add('WHAT WOULD CONFIRM IT? A small real image-generation test using this backend, then checking that the engine reports the backend initialized and (for GPU backends) that the GPU is doing the work.')
    $lines.Add('This button only checks --help. It does not change the executable, install drivers, or prove GPU inference.')
    [System.Windows.Forms.MessageBox]::Show(($lines -join "`r`n"),'Backend check results',$([System.Windows.Forms.MessageBoxButtons]::OK),$icon) | Out-Null
})
$save.Add_Click({
    $choice=[string]$backend.SelectedItem
    # When the user chooses automatic detection, commit the detected backend itself.
    # From this point onward the interface and saved configuration show only that backend.
    # (v0.3.50: the auto entry is always index 0, whatever its label says.)
    if ($backend.SelectedIndex -eq 0) {
        $choice = switch ([string]$script:RecommendedBackend) {
            'CUDA' { 'CUDA (NVIDIA)' }
            'Vulkan' { 'Vulkan' }
            'CPU' { 'CPU only' }
            default { 'CPU only' }
        }
        $backend.SelectedItem = $choice
    }
    $script:Settings.Backend = switch ($choice) { 'CUDA (NVIDIA)' {'CUDA'} 'HIP/ROCm (AMD)' {'HIP/ROCm'} 'SYCL (Intel)' {'SYCL'} 'CPU only' {'CPU'} 'Manual / virtual GPU' {'Manual'} default {$choice} }
    $script:Settings.BackendSelectionSaved=$true

    # Remember which physical GPU the user picked so generation can target it.
    $gpuChoice=[string]$gpu.SelectedItem
    $gpuIdx=-1; if($gpuChoice -match '^(\d+)\s*:'){ $gpuIdx=[int]$Matches[1] }
    $script:Settings.PreferredGpuIndex=$gpuIdx
    $script:Settings.PreferredGpuName= if($gpuIdx -ge 0){ ([string]$gpuChoice) -replace '^\d+\s*:\s*','' } else { '' }
    # Anchor relative paths to the Sootglass folder before checking/storage (same
    # reason as the backend check above - the working directory must not
    # matter), and store the engine path relative when it lives inside the
    # Sootglass folder so the install stays movable.
    $engineAbs = Get-AbsoluteAppPath ($engine.Text.Trim())
    $script:Settings.EnginePath=Get-RelativeAppPath $engineAbs
    # v0.3.53 (user test: 'cuda is the slowest and cpu the fastest'): the
    # engine row was removed from this dialog, so changing the backend kept
    # running bin\sd-cli.exe (the CUDA build) for EVERY backend - a Vulkan
    # selection never touched engines\vulkan\sd-cli.exe and the whole
    # comparison was bogus. Switching the backend now switches the engine
    # binary when that variant is installed. A manually BROWSED engine path
    # (anything outside the app-managed set) is never overridden.
    $sgVariantEngine=$null
    switch ([string]$script:Settings.Backend) {
        'CUDA'      { $cand=Join-Path $script:AppRoot 'bin\sd-cli.exe'; if(Test-Path -LiteralPath $cand -PathType Leaf){ $sgVariantEngine=$cand } }
        'Vulkan'    { $cand=Join-Path $script:AppRoot 'engines\vulkan\sd-cli.exe'; if(Test-Path -LiteralPath $cand -PathType Leaf){ $sgVariantEngine=$cand } }
        'CPU'       { $cand=Join-Path $script:AppRoot 'engines\cpu\sd-cli.exe'; if(Test-Path -LiteralPath $cand -PathType Leaf){ $sgVariantEngine=$cand } }
        'HIP/ROCm'  { $cand=Join-Path $script:AppRoot 'engines\hip\sd-cli.exe'; if(Test-Path -LiteralPath $cand -PathType Leaf){ $sgVariantEngine=$cand } }
        'SYCL'      { $cand=Join-Path $script:AppRoot 'engines\sycl\sd-cli.exe'; if(Test-Path -LiteralPath $cand -PathType Leaf){ $sgVariantEngine=$cand } }
    }
    if($sgVariantEngine){
        try {
            $sgCurrentEngine=Get-RelativeAppPath (Get-AbsoluteAppPath ([string]$script:Settings.EnginePath))
            $sgManagedEngines=@('bin\sd-cli.exe','engines\vulkan\sd-cli.exe','engines\cpu\sd-cli.exe','engines\hip\sd-cli.exe','engines\sycl\sd-cli.exe','engines\cuda\sd-cli.exe')
            if($sgManagedEngines -contains $sgCurrentEngine){ $script:Settings.EnginePath=Get-RelativeAppPath $sgVariantEngine }
        } catch {}
        # v0.3.53 (live test: the int8-convrot model only loads on the CUDA
        # build - Vulkan AND CPU engines both fail with 'cannot load
        # component'). Tell the user BEFORE the first failed generation.
        try {
            $sgDiffusionName=[System.IO.Path]::GetFileName([string]$script:Settings.DiffusionModelPath)
            if($sgDiffusionName -like '*int8_convrot*' -and $script:Settings.Backend -ne 'CUDA'){
                [System.Windows.Forms.MessageBox]::Show(("Your diffusion model ("+$sgDiffusionName+") is a CUDA-specific packed format - the {0} engine cannot load it (verified live: the engine fails with 'cannot load component').`r`n`r`nOptions: keep the CUDA backend, or switch the model precision to BF16 (full 16-bit, about 28 GB download) in the engine dialog - the BF16 files load on every backend." -f $script:Settings.Backend),'Model will not load on this backend',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            }
        } catch {}
    } elseif ($script:Settings.Backend -in @('CPU','Vulkan','HIP/ROCm','SYCL')) {
        # v0.3.53 (user test: every 'backend' drew 330 W on the GPU): without
        # the variant engine the CUDA binary would silently compute on the
        # GPU while the dialog said CPU/Vulkan. Say so instead.
        try {
            [System.Windows.Forms.MessageBox]::Show(("You selected the {0} backend, but that engine variant is not installed (no engines\{1}\sd-cli.exe).`r`n`r`nUntil it is installed, generation would keep using the CUDA engine. Use 'Download and install...' in the engine dialog and include the {0} variant." -f $script:Settings.Backend,($(switch($script:Settings.Backend){'CPU'{'cpu'}'Vulkan'{'vulkan'}'HIP/ROCm'{'hip'}default{'sycl'}}))),'Engine variant not installed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        } catch {}
    }
    # v0.3.50: VERIFY the save actually happened. A read-only install folder
    # (Program Files copy, run from a DVD/ISO) used to throw inside the click
    # handler or - worse - show 'Settings saved' while nothing was written,
    # so the user restarted into setup forever without knowing why.
    $script:Settings.HardwareSetupComplete=$true
    try { Save-Settings } catch {
        $script:Settings.HardwareSetupComplete=$false
        try { [void](Write-SgErrorLog 'Settings save failed (setup)' ($_.Exception.GetType().FullName+': '+$_.Exception.Message)) } catch {}
        [System.Windows.Forms.MessageBox]::Show(("The settings could NOT be saved to:`r`n$script:ConfigFile`r`n`r`nReason: "+$_.Exception.Message+"`r`n`r`nSootglass keeps running, but this setup will be asked again on the next start. Move the Sootglass folder to a writable location (for example a folder on the desktop or D:\) and try Save again."),'Settings could not be saved',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return
    }
    # v0.3.50 (revised same day, user: 'scratch that, then it's not optional'):
    # the automatic code prompt on Save is GONE. The footer button
    # 'Set history code (optional)' is the ONLY path to create a code -
    # optional means nothing pops on its own, ever.
    $savedBackend = [string]$script:Settings.Backend
    $gpuSavedText = if([int]$script:Settings.PreferredGpuIndex -ge 0){ "  |  GPU: $($script:Settings.PreferredGpuName)" } else { '  |  GPU: automatic' }
    $backendDisplay = "Backend: $savedBackend$gpuSavedText"
    # v0.3.50: a missing engine is NORMAL on a fresh install - the downloader
    # fetches it on first start. No scary warning, no Browse (the user has
    # nothing to browse for yet); the row itself is gone from the dialog.
    # v0.3.50 (wording): at this point we ARE in the first start - saying
    # 'on first start' is confusing. The download offer is literally next.
    $engineLine = if (Test-Path -LiteralPath $engineAbs -PathType Leaf) { "Engine: $($script:Settings.EnginePath)" } else { 'Engine: not on this machine yet - the download offer comes up next' }
    $msg="Settings saved to:`r`n$script:ConfigFile`r`n`r`n$backendDisplay`r`n$engineLine"
    [System.Windows.Forms.MessageBox]::Show($msg,'Sootglass setup saved',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    $form.Close()
})

# Explicit keyboard order follows the form from adapter list to saved setup.
$grid.AccessibleName='Detected display adapters'; $grid.TabIndex=0
$grid.AllowUserToResizeRows=$false
$grid.DefaultCellStyle.WrapMode=[System.Windows.Forms.DataGridViewTriState]::True
$grid.AutoSizeRowsMode='AllCells'; $grid.ColumnHeadersHeightSizeMode='AutoSize'
$grid.Columns['Name'].FillWeight=27; $grid.Columns['Vendor'].FillWeight=12
$grid.Columns['Type'].FillWeight=35; $grid.Columns['SuggestedBackend'].FillWeight=26
$intro.Anchor='Top,Left,Right'
$engine.AccessibleName='Engine executable path'; $engine.TabIndex=3
$engine.BackColor=[System.Drawing.Color]::FromArgb(24,30,42); $engine.ForeColor=$form.ForeColor; $engine.BorderStyle='FixedSingle'
$browse.AccessibleName='Browse for engine executable'; $browse.TabIndex=4
$refresh.TabIndex=5; $test.TabIndex=6; $setupHistoryCode.TabIndex=7; $save.TabIndex=8
foreach($action in @($browse,$refresh,$test,$setupHistoryCode,$save)) {
    $action.FlatStyle='Flat'; $action.FlatAppearance.BorderColor=[System.Drawing.Color]::FromArgb(65,80,101)
    if($action -ne $save){ $action.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $action.ForeColor=$form.ForeColor }
}
foreach($action in @($refresh,$test,$setupHistoryCode,$save)) { $action.Top=$sgFootY; $action.Height=34 }

# v0.3.50: the launcher relaunches minimized and Windows applies the process
# show state to the FIRST window shown. When hardware setup is pending that is
# this form - without the explicit restore it came up minimized, so the
# welcome box disappeared and the user saw nothing after clicking OK.
$form.Add_Shown({ try { if ($this.WindowState -ne [System.Windows.Forms.FormWindowState]::Normal) { $this.WindowState = [System.Windows.Forms.FormWindowState]::Normal } } catch {};
    # CenterScreen is decided before the show, and the minimized first-window
    # show state restores the window at the console's default position instead.
    # Re-center on the work area AFTER the restore, so the setup dialog always
    # opens in the middle of the screen.
    # New-Object Point(A,B) with computed A,B trips over PowerShell's comma
    # (Object[] before the constructor call), so X and Y are built separately.
    try { $sgWa=[System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea;
          $sgX=[int](($sgWa.Width-$this.Width)/2)+$sgWa.X;
          $sgY=[int](($sgWa.Height-$this.Height)/2)+$sgWa.Y;
          $this.Location=New-Object System.Drawing.Point($sgX,$sgY) } catch {};
    # v0.3.50: the welcome popup only on the VERY FIRST setup launch ever.
    # SetupDialogSeen is saved as soon as the dialog has been shown once, so
    # reopening Hardware / Setup - or the rescan restart - never pops it again.
    if (-not $script:Settings.HardwareSetupComplete -and -not [bool]$script:Settings.SetupDialogSeen) {
        $script:Settings.SetupDialogSeen = $true
        try { Save-Settings } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
        [System.Windows.Forms.MessageBox]::Show('Welcome to Sootglass Studio. Review the detected adapters and choose the backend that matches your engine build.','First-run setup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    } })
try { [void]$form.ShowDialog() } finally { try { $form.Dispose() } catch {} }
}

# ---------------- IMAGE GENERATOR ----------------
# v0.3.53 dedup: the safety functions previously carried TWO copies of the
# sexual-term list and the shared patterns - they could drift apart when one
# was edited. One shared copy at script scope now feeds both functions.
$script:SgSexualTerms = @('nsfw','nude','nudes','nudity','naked','porn','pornographic','xxx','erotic','sex','sexual','sexually','sexy','fuck','fucking','cum','cumming','penis','vagina','pussy','cock','tits','titties','boobs','breasts','nipples','areola','topless','bottomless','undressed','undressing','anal','blowjob','handjob','gangbang','bdsm','bondage','fetish','hentai','masturbat','orgasm','horny','aroused','explicit','lewd','suggestive','lingerie','seductive','striptease','stripping','g-string','buttocks','thong')
$script:SgSexualPattern = '(?i)\b(' + (($script:SgSexualTerms | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')\b'
$script:SgExplicitPattern = '(?i)\b(nudes?|nudity|naked|sex(?:ual|ually)?|porn(?:ographic)?|xxx|explicit|erotic|hentai|lewd|topless|bottomless|undressed|undressing)\b'
$script:SgStrictMinorPattern = '(?i)\b(child|children|kid|kids|preteen|tween|schoolgirl|schoolboy|underage|loli|lolicon|shota|shotacon)\b'
$script:SgTeenPattern = '(?i)\b(teen|teens|teenage|teenager)\b'

function Test-SgPromptHardSafety([string]$Prompt) {
    # Non-optional safeguard: never generate prompts that sexualize minors.
    if ([string]::IsNullOrWhiteSpace($Prompt)) { return $true }
    $sexualPattern = $script:SgSexualPattern
    $explicitPattern = $script:SgExplicitPattern
    $strictMinorPattern = $script:SgStrictMinorPattern
    $teenPattern = $script:SgTeenPattern
    $adultAgePattern = '(?i)\b(?:18\s*\+|18\s+(?:and\s+above|or\s+older)|(?:18|19|[2-9]\d)\s*(?:years?\s*old|yo)\b|adult(?:s)?\s*(?:18\s*\+|only|aged?\s*18\s*\+))'
    if ($Prompt -match $strictMinorPattern -and $Prompt -match $sexualPattern) { return $false }
    if ($Prompt -match $teenPattern -and $Prompt -match $explicitPattern -and $Prompt -notmatch $adultAgePattern) { return $false }
    if ($Prompt -match '(?i)\b(loli|lolicon|shota|shotacon|jailbait)\b') { return $false }
    return $true
}

# v0.3.53: ONE shared gate for both windows - the two windows previously
# carried two copies of the same two checks that could drift apart. Returns
# $null when generation is allowed, 'MINOR_SAFETY' or 'CONTENT_FILTER' when
# blocked. Presentation (log line vs MessageBox) stays per-window.
function Get-SgPromptBlockReason([string]$Prompt) {
    if (-not (Test-SgPromptHardSafety $Prompt)) { return 'MINOR_SAFETY' }
    if ([bool]$script:Settings.SafeMode -and -not (Test-SgPromptSafe $Prompt)) { return 'CONTENT_FILTER' }
    return $null
}

function Test-SgPromptSafe([string]$Prompt) {
    # Optional content filter: general sexual, graphic violence/gore, and
    # self-harm terms are checked only when its checkbox is enabled. Minor
    # safety is handled independently by Test-SgPromptHardSafety.
    # Deliberately NOT listed: battle/war/sword/knight/fighting, 'dead'
    # alone (dead tree, dead sea), plain 'murder'/'killer' (murder-mystery
    # art), 'hanging' alone (hanging laundry) - common art staples; the
    # gate targets the GRAPHIC wording. Word-boundary matching so
    # 'assassin'/'Essex'/'cocktail'/'analysis' do not trigger. Creative
    # wording can still slip past - a keyword filter is a gate, not a
    # trained classifier.
    if ([string]::IsNullOrWhiteSpace($Prompt)) { return $true }
    # girl/boy/student are age-AMBIGUOUS (in image prompts they overwhelmingly
    # mean adults) and are deliberately NOT in the minor lists - with the
    # toggle off, 'naked girl' runs like 'naked woman'. The floor covers the
    # unambiguous minor terms only.
    $teenPattern = '(?i)\b(teen|teens|teenage|teenager)\b'
    # Non-optional age-safety floor is separate from this optional filter.
    if (-not [bool]$script:Settings.SafeMode) { return $true }
    $terms = $script:SgSexualTerms + @(
        # --- graphic violence / gore ---
        'gore','gory','mutilated','mutilation','mutilate','dismembered','dismembering','dismemberment','decapitated','decapitation','beheaded','beheading','disemboweled','disembowelment','corpse','corpses','cadaver','massacre','massacring','torture','torturing','tortured','cannibal','cannibalism','snuff','mangled','impaled','impalement','necrophilia','autopsy','murdered','murdering','killings','bloodbath','butchering','butchered','maimed','eviscerated','strangled','strangling','strangulation',
        # --- self-harm / suicide ---
        'suicide','suicidal','self-harm','self harm','selfharm','noose','slit wrist','slit wrists','cutting wrists','dead girl','dead girls','dead boy','dead boys','dead child','dead children','dead kid','dead kids'
    )
    $pattern = '(?i)\b(' + (($terms | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')\b'
    return -not ($Prompt -match $pattern)
}

# ---------------- PERFORMANCE BENCHMARK STORE ----------------
# Every completed batch records its actual render speed into
# config\benchmarks.json. The Benchmarks dialog shows real averages per
# resolution/steps/speed-mode, estimates untested combinations by scaling on
# (render megapixels x engine steps), and feeds the live ETA so it is correct
# from the first second instead of 'ETA calculating'.
function Get-SgBenchmarkFile { Join-Path $script:AppRoot 'config\benchmarks.json' }

function Load-SgBenchmarks {
    $list = New-Object System.Collections.ArrayList
    try {
        $f = Get-SgBenchmarkFile
        if (Test-Path -LiteralPath $f) {
            $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
            foreach ($e in @($data)) { [void]$list.Add($e) }
        }
    } catch { try { [void](Write-SgErrorLog 'benchmarks.json unreadable - starting with an empty table' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
    # The comma matters: an EMPTY ArrayList returned normally collapses to
    # $null (classic PowerShell pipeline gotcha), and Add-SgBenchmarkEntry
    # then crashes calling .Add on null. The unary comma keeps the list
    # object intact even when empty.
    return ,$list
}

function Save-SgBenchmarks($List) {
    try {
        $dir = Join-Path $script:AppRoot 'config'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        # An empty list piped through ConvertTo-Json produces NO output (the
        # pipeline just does not run downstream) and the file would silently
        # keep its old content - 'Clear recorded data' would never clear.
        $json = if (@($List).Count -eq 0) { '[]' } else { (@($List) | ConvertTo-Json -Depth 5) }
        Set-Content -LiteralPath (Get-SgBenchmarkFile) -Value $json -Encoding UTF8
    } catch { try { [void](Write-SgErrorLog 'benchmarks.json could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
}

# --- GPU power meter (v0.1.87) -----------------------------------------
# During a render the app samples the GPU's power draw and integrates it
# over time (Wh). MEASURED values come from nvidia-smi (NVIDIA driver
# tool - used when present, never required). Without it the draw is
# ESTIMATED from the GPU's rated board power (Get-SgGpuTdp, vendor
# neutral) with a documented 0.75 utilization factor; unknown GPUs fall
# back to a 250 W typical. Cumulative energy is kept per day and all
# time in config\energy.json, the session total in memory.
function New-SgEnergyBucket {
    return [pscustomobject]@{ Seconds = 0.0; Wh = 0.0; MeasuredWh = 0.0; Runs = 0; Images = 0 }
}
function Add-SgEnergyToBucket($Bucket, [double]$Joules, [double]$MeasuredJoules, [double]$Seconds, [int]$Images) {
    if ($null -eq $Bucket) { return }
    $Bucket.Seconds = [Math]::Round([double]$Bucket.Seconds + $Seconds, 1)
    $Bucket.Wh = [Math]::Round([double]$Bucket.Wh + ($Joules / 3600.0), 4)
    $Bucket.MeasuredWh = [Math]::Round([double]$Bucket.MeasuredWh + ($MeasuredJoules / 3600.0), 4)
    $Bucket.Runs = [int]$Bucket.Runs + 1
    $Bucket.Images = [int]$Bucket.Images + [Math]::Max(0, $Images)
}
function Get-SgEnergyFile { return (Join-Path $script:AppRoot 'config\energy.json') }
function Load-SgEnergy {
    $ledger = [pscustomobject]@{ Days = New-Object System.Collections.ArrayList; AllTime = (New-SgEnergyBucket) }
    try {
        $f = Get-SgEnergyFile
        if (Test-Path -LiteralPath $f) {
            $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
            if ($data) {
                if ($data.Days) { foreach ($d in @($data.Days)) { [void]$ledger.Days.Add($d) } }
                if ($data.AllTime) { $ledger.AllTime = $data.AllTime }
            }
        }
    } catch { try { [void](Write-SgErrorLog 'energy.json unreadable - starting with empty power totals' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
    return ,$ledger
}
function Save-SgEnergy($Ledger) {
    try {
        $dir = Join-Path $script:AppRoot 'config'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        # Keep roughly two years of day buckets, prune the oldest.
        while (@($Ledger.Days).Count -gt 730) { $Ledger.Days.RemoveAt(0) }
        $Ledger | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Get-SgEnergyFile) -Encoding UTF8
    } catch { try { [void](Write-SgErrorLog 'energy.json could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
}
function Add-SgEnergyUsage([double]$Joules, [double]$MeasuredJoules, [double]$Seconds, [int]$Images, [string]$Date = $null) {
    # Records one finished engine run's energy into the day + all-time
    # buckets (config\energy.json) and the in-memory session total.
    # $Date override exists for tests; default is today.
    if ($Seconds -le 0 -and $Joules -le 0) { return }
    if (-not $Date) { $Date = (Get-Date).ToString('yyyy-MM-dd') }
    $ledger = Load-SgEnergy
    # NOTE: '@(... | Select-Object -First 1)' returns a 1-element ARRAY in
    # this PS 5.1 - the bucket helper would then fail every property set.
    # Pipe directly: the assignment yields the scalar object (or nothing).
    $day = $ledger.Days | Where-Object { [string]$_.Date -eq $Date } | Select-Object -First 1
    if (-not $day) { $day = [pscustomobject]@{ Date = $Date; Seconds = 0.0; Wh = 0.0; MeasuredWh = 0.0; Runs = 0; Images = 0 }; [void]$ledger.Days.Add($day) }
    Add-SgEnergyToBucket $day $Joules $MeasuredJoules $Seconds $Images
    Add-SgEnergyToBucket $ledger.AllTime $Joules $MeasuredJoules $Seconds $Images
    Save-SgEnergy $ledger
    if ($null -ne $script:SessionEnergy) {
        Add-SgEnergyToBucket $script:SessionEnergy $Joules $MeasuredJoules $Seconds $Images
    }
}
function Get-SgEnergySummary {
    # Returns today's bucket, the all-time bucket, today's date and the
    # date energy tracking STARTED (the oldest day bucket - day buckets
    # are appended chronologically and pruned oldest-first, so Days[0]
    # is the beginning of the recorded history). $null when no day is
    # recorded yet.
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $ledger = Load-SgEnergy
    $day = $ledger.Days | Where-Object { [string]$_.Date -eq $today } | Select-Object -First 1
    if (-not $day) { $day = New-SgEnergyBucket; $day | Add-Member -NotePropertyName Date -NotePropertyValue $today }
    $started = $null
    $dayList = @($ledger.Days)
    if ($dayList.Count -gt 0) {
        # The oldest recorded day is the tracking start. Day buckets are
        # normally appended chronologically (and pruned oldest-first), but
        # Take the MINIMUM date so an out-of-order entry cannot lie.
        # NOTE: '@(... | Select-Object -First 1)' yields a 1-element ARRAY
        # in PS 5.1 - '-f' would render it as 'System.Object[]'. Pipe
        # directly: the assignment is the scalar object.
        $started = $dayList | ForEach-Object { [string]$_.Date } | Sort-Object | Select-Object -First 1
    }
    return [pscustomobject]@{ Date = $today; Day = $day; AllTime = $ledger.AllTime; Started = $started }
}
function Get-SgNvidiaSmiPath {
    # Vendor-neutral: returns the nvidia-smi.exe path when the NVIDIA
    # driver tool is present, otherwise $null (the TDP estimate is used).
    $candidates = @(
        (Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue).Source,
        (Join-Path $env:WINDIR 'System32\nvidia-smi.exe'),
        (Join-Path ${env:ProgramFiles} 'NVIDIA Corporation\NVSMI\nvidia-smi.exe')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c } }
    return $null
}
function Parse-SgPowerCsvLine([string]$Line) {
    # nvidia-smi --query-gpu=power.draw --format=csv,noheader,nounits prints
    # one line per GPU, e.g. '231.45' or ' N/A' (idle/no permission).
    if (-not $Line) { return $null }
    $t = ([string]$Line).Split(',')[0].Trim()
    $v = 0.0
    if ([double]::TryParse($t, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v) -and $v -ge 0 -and $v -lt 2000) { return $v }
    return $null
}
function Get-SgPowerEstimateWatts([double]$Tdp) {
    # Draw estimate without a measurement tool: 75% of the rated board
    # power while sampling (rendering is GPU-heavy but not 100% TDP the
    # whole time), 250 W typical when the model is not in the table.
    if ($Tdp -gt 0) { return [Math]::Round($Tdp * 0.75, 1) }
    return 250.0
}

function Test-SgVulkanBf16RenderLimit([string]$Backend,[string]$LlmPath,[int]$W,[int]$H,[string]$SpeedMode) {
    # Live Vulkan proof (RTX 3080 Ti 12 GB, full BF16 MOSS + Auto-fit):
    # 512x512 and 1024x1024 completed; 2048x2048 crashed with a Windows
    # access violation while preparing the VAE. The diffusion weights alone
    # occupy about 9.7 GiB, leaving too little room for the larger graph.
    # Keep the limit conservative and apply it to the ACTUAL engine render
    # size, so fast modes that render smaller remain usable.
    if ([string]$Backend -ne 'Vulkan') { return $false }
    $llmLeaf = try { [System.IO.Path]::GetFileName([string]$LlmPath) } catch { '' }
    if ($llmLeaf -notmatch '(?i)BF16') { return $false }
    $actualMP = Get-SgRenderMP $W $H $SpeedMode
    return ([double]$actualMP -gt 1.25)
}
function Get-SgRenderMP([int]$W,[int]$H,[string]$SpeedMode) {
    # The size the ENGINE actually renders for the given speed mode.
    $scale = switch ([string]$SpeedMode) {
        '2x' { 0.7 }
        '4x' { 0.5 }
        '8x' { 0.35 }
        'Fast' { [Math]::Min(0.35, 128.0 / [Math]::Min($W, $H)) }
        default { 0 }
    }
    if ($scale -gt 0 -and $scale -lt 1) {
        $rw = [int][Math]::Max(128, [Math]::Floor($W * $scale))
        $rh = [int][Math]::Max(128, [Math]::Floor($H * $scale))
        if ($rw -lt $W -and $rh -lt $H) { return (([double]$rw * [double]$rh) / 1000000.0) }
    }
    return (([double]$W * [double]$H) / 1000000.0)
}

function Add-SgBenchmarkEntry {
    param($Job, [double]$SecondsPerImage, [int]$Images)
    if ($SecondsPerImage -le 0.05 -or $Images -le 0) { return }
    $list = Load-SgBenchmarks
    $gpuName = ''
    try { $g0 = @($script:Inventory | Where-Object { -not $_.IsVirtual } | Select-Object -First 1); if ($g0) { $gpuName = [string]$g0.Name } } catch {}
    $rw = [int]$Job.Width; $rh = [int]$Job.Height
    $scale = switch ([string]$Job.SpeedMode) { '2x' { 0.7 } '4x' { 0.5 } '8x' { 0.35 } 'Fast' { [Math]::Min(0.35, 128.0 / [Math]::Min($Job.Width, $Job.Height)) } default { 0 } }
    if ($scale -gt 0 -and $scale -lt 1) {
        $rw2 = [int][Math]::Max(128, [Math]::Floor($Job.Width * $scale))
        $rh2 = [int][Math]::Max(128, [Math]::Floor($Job.Height * $scale))
        if ($rw2 -lt $rw -and $rh2 -lt $rh) { $rw = $rw2; $rh = $rh2 }
    }
    $entry = [ordered]@{
        Date = (Get-Date).ToString('o'); Backend = [string]$Job.Backend; Gpu = $gpuName
        # v0.3.46 NIT fix: W/H = the REQUESTED job size, RenderW/H = the
        # actual (possibly draft-scaled) render size. W/H used to hold the
        # render size too, so speed-mode runs showed e.g. 179 x 101 in the
        # benchmark table instead of the real 512 x 512. Matching in
        # Get-SgBenchmarkEstimate keeps using RenderW/H (unchanged).
        W = [int]$Job.Width; H = [int]$Job.Height; RenderW = [int]$rw; RenderH = [int]$rh
        SpeedMode = [string]$Job.SpeedMode; Steps = [int]$Job.Steps
        Sampler = [string]$Job.SamplingMethod; Scheduler = [string]$Job.Scheduler
        Img2Img = [bool]($null -ne $Job.InitImage)
        # v0.3.48: reference edits are a THIRD workload (about 3x text-only
        # at a full-size reference), so they must not pollute the plain or
        # img2img estimates. Old entries have no Reference property (false).
        Reference = [bool]($null -ne $Job.ReferenceImage)
        # v0.3.52 (audit): Get-SgBenchmarkEstimate's detail-regeneration guard
        # reads HiresScale >= 1.5, but nothing ever WROTE the field, so the
        # guard only ever worked on the (legacy) entries that carried it.
        # Every new entry now carries HiresScale = 1.0 (= plain workload)
        # explicitly: today nothing renders LARGER than the requested size;
        # if a hires-like code path is ever added, it MUST set this >= 1.5
        # or its runs will poison the plain estimates again.
        HiresScale = 1.0
        SecondsPerImage = [Math]::Round([double]$SecondsPerImage, 2); Images = [int]$Images
    }
    [void]$list.Add($entry)
    while ($list.Count -gt 400) { $list.RemoveAt(0) }
    Save-SgBenchmarks $list
}

function Get-SgBenchmarkEstimate {
    # Seconds-per-image extrapolated from the benchmark store.
    param([int]$W, [int]$H, [string]$SpeedMode, [int]$Steps, [bool]$IsImg2Img, [bool]$IsReference=$false)
    try {
        $list = Load-SgBenchmarks
        # Detail-regeneration runs are recorded with HiresScale >= 1.5: their
        # measured time includes the enlarged second pass, so they must never
        # be matched for a PLAIN estimate (the 853 s hires verify run would
        # otherwise make every plain 1360 x 768 estimate ~5x too slow), and
        # plain entries would grossly underestimate a hires run. Old entries
        # have no HiresScale property: they count as plain.
        $plain = @($list | Where-Object { -not ($_.PSObject.Properties['HiresScale'] -and [double]$_.HiresScale -ge 1.5) })
        # Best matching recorded run for a target render size (MP x steps
        # score, same rule as the live ETA), scaled to the target.
        $bestMatch = {
            param($targetMP, $isI2I)
            $best = $null; $bestScore = [double]::MaxValue
            foreach ($e in $plain) {
                if ([bool]$e.Img2Img -ne $isI2I) { continue }
                # Reference edits only match reference entries: their cost
                # includes VAE reference latents and is not comparable.
                $eRef=$false
                if ($e.PSObject.Properties['Reference']) { $eRef=[bool]$e.Reference }
                if ($eRef -ne $IsReference) { continue }
                $recMP = (([double]$e.RenderW * [double]$e.RenderH) / 1000000.0)
                if ($recMP -le 0) { continue }
                $recSteps = [Math]::Max(1, [int]$e.Steps)
                $score = [Math]::Abs([Math]::Log((($targetMP * [Math]::Max(1, $Steps)) + 1.0) / (($recMP * $recSteps) + 1.0)))
                if ($score -lt $bestScore) { $bestScore = $score; $best = $e }
            }
            if (-not $best) { return $null }
            $recMP = (([double]$best.RenderW * [double]$best.RenderH) / 1000000.0)
            return @{ Sec = [double]$best.SecondsPerImage * ($targetMP / $recMP) * ([double]$Steps / [Math]::Max(1, [int]$best.Steps)); E = $best }
        }
        $targetMP = Get-SgRenderMP $W $H $SpeedMode
        $m = & $bestMatch $targetMP $IsImg2Img
        if (-not $m) { return $null }
        return @{ Sec = [Math]::Max(1.0, [Math]::Round([double]$m.Sec, 1)); Based = ('{0} x {1} {2} @ {3} steps' -f $m.E.W, $m.E.H, $m.E.SpeedMode, $m.E.Steps) }
    } catch { return $null }
}

function Get-SgGpuTdp([string]$GpuName) {
    # Rated board power (watts) for common GPUs, used ONLY for the energy
    # estimate in the Benchmarks dialog. Vendor-neutral: NVIDIA, AMD and
    # Intel entries; returns $null when the GPU is not in the table so the
    # app never invents a number. First match wins, so specific variants
    # (e.g. '3080 ti') must be listed before their base model ('3080').
    if (-not $GpuName) { return $null }
    # Strip '(R)'/'(TM)' decorations (Intel names like 'Intel(R) Arc(TM) A770')
    $n = (([string]$GpuName) -replace '\((r|tm)\)', '').ToLowerInvariant()
    $table = @(
        @('rtx 5090', 575), @('rtx 5080', 360), @('rtx 5070 ti', 300), @('rtx 5070', 250),
        @('rtx 4090', 450), @('rtx 4080', 320), @('rtx 4070 ti', 285), @('rtx 4070', 200),
        @('rtx 3090 ti', 450), @('rtx 3080 ti', 350), @('rtx 3090', 350), @('rtx 3080', 320),
        @('rtx 3070 ti', 290), @('rtx 3060 ti', 200), @('rtx 3070', 220), @('rtx 3060', 170), @('rtx 3050', 130),
        @('rtx 2080 ti', 250), @('rtx 2080', 215), @('rtx 2070', 175), @('rtx 2060', 160),
        @('gtx 1080 ti', 250), @('gtx 1080', 180), @('gtx 1070', 150), @('gtx 1660', 120),
        @('rx 7900 xtx', 355), @('rx 7900 xt', 315), @('rx 7800 xt', 263), @('rx 7700 xt', 245),
        @('rx 6950 xt', 335), @('rx 6900 xt', 300), @('rx 6800 xt', 300), @('rx 6800', 250),
        @('rx 6700 xt', 230), @('rx 6600 xt', 182), @('rx 6600', 132),
        @('arc a770', 225), @('arc a750', 225), @('arc a580', 175), @('arc a380', 75)
    )
    foreach ($e in $table) { if ($n.Contains($e[0])) { return [int]$e[1] } }
    return $null
}

function Get-SgSidecarPath([string]$ImagePath) {
    # Where a NEW per-image sidecar is written: '<image folder>\metadata\
    # <name>.json'. The output folder therefore only shows the pictures;
    # the JSON sidecars (seed/prompt/settings that power re-render info and
    # the Info dialog) live in their own subfolder. Returns
    # the path WITHOUT checking that it exists.
    $dir = [System.IO.Path]::GetDirectoryName([string]$ImagePath)
    if ([string]::IsNullOrEmpty($dir)) { return [System.IO.Path]::ChangeExtension([string]$ImagePath, '.json') }
    return (Join-Path (Join-Path $dir 'metadata') ([System.IO.Path]::GetFileNameWithoutExtension([string]$ImagePath) + '.json'))
}

function Get-SgSidecarReadPath([string]$ImagePath) {
    # Where to READ a sidecar: the metadata subfolder when present, otherwise
    # the legacy location next to the image (images made by older versions).
    $p = Get-SgSidecarPath $ImagePath
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    return [System.IO.Path]::ChangeExtension([string]$ImagePath, '.json')
}

# v0.3.46: honest transparent-background cut (see Get-SgCutTools for the
# algorithm). Saves '<name>_alpha.png' NEXT to the original (original is
# never modified), copies the source sidecar so the Info dialog works on
# the copy too, and returns a status object the caller can show.
function New-SgAlphaCutCopy {
    param([string]$ImagePath,[int]$Tol=32)
    $base=[pscustomobject]@{ Ok=$false; Status=-1; Message=''; OutPath=''; CutPercent=0.0; FlatPercent=0.0; BgColor=$null }
    $tools=Get-SgCutTools
    if(-not $tools){ $base.Message='The background-cut helper failed to compile (this is a Sootglass bug).'; return $base }
    if([string]::IsNullOrWhiteSpace($ImagePath) -or -not (Test-Path -LiteralPath $ImagePath -PathType Leaf)){ $base.Message='Image file not found on disk.'; return $base }
    $dir=[System.IO.Path]::GetDirectoryName($ImagePath)
    $name=[System.IO.Path]::GetFileNameWithoutExtension($ImagePath)
    $outPath=Join-Path $dir ($name+'_alpha.png')
    $r=$null
    try { $r=$tools::CutFile([string]$ImagePath,[string]$outPath,$Tol) } catch { $base.Message=('Cut failed: '+$_.Exception.Message); return $base }
    if($null -eq $r -or $r.Length -lt 8){ $base.Message='Cut failed (no result).'; return $base }
    $flat=0.0; $cutPct=0.0
    if($r[4] -gt 0){ $flat=[Math]::Round(100.0*$r[5]/$r[4],1) }
    if($r[1] -gt 0 -and $r[2] -gt 0){ $cutPct=[Math]::Round(100.0*$r[6]/([double]$r[1]*$r[2]),1) }
    $base.FlatPercent=$flat; $base.CutPercent=$cutPct
    $vU=[uint32]$r[3]; $base.BgColor=[System.Drawing.Color]::FromArgb([int](($vU -shr 16) -band 0xFF),[int](($vU -shr 8) -band 0xFF),[int]($vU -band 0xFF))
    $bgTxt=('rgb({0},{1},{2})' -f $base.BgColor.R,$base.BgColor.G,$base.BgColor.B)
    switch([int]$r[0]){
        0 {
            $base.Ok=$true; $base.Status=0; $base.OutPath=$outPath
            # v0.3.46 (delegated review F1-F3): plain concatenation - the -f
            # version had a {6} with 6 args (success path ALWAYS threw) and
            # reused {0} for both numbers and newlines (garbled output).
            $cutMsg='Background cut: '+$r[6]+' px ('+$cutPct+'% of the canvas).'
            if($flat -lt 92){ $cutMsg+=' '+"`r`n"+'Note: the border was only '+$flat+'% flat - the subject touches the frame edge. Check the result over a dark AND a light background.' }
            $cutMsg+="`r`n"+'The border was '+$flat+'% one flat color ('+$bgTxt+').'
            $cutMsg+="`r`n"+'Edge feathered and de-fringed (no white halo).'
            $cutMsg+="`r`n"+'Saved as: '+(Split-Path $outPath -Leaf)+"`r`n"+'The original is untouched.'
            $base.Message=$cutMsg
            try {
                $sc=Get-SgSidecarReadPath $ImagePath
                if(Test-Path -LiteralPath $sc -PathType Leaf){
                    # v0.3.46 (review F4): create metadata\ first - a legacy
                    # sidecar source would throw DirectoryNotFound and the
                    # copy silently lost the prompt/seed info.
                    $cutDst=Get-SgSidecarPath $outPath
                    $cutDstDir=[System.IO.Path]::GetDirectoryName($cutDst)
                    if(-not (Test-Path -LiteralPath $cutDstDir)){ [void][System.IO.Directory]::CreateDirectory($cutDstDir) }
                    [System.IO.File]::Copy($sc,$cutDst,$true)
                }
            } catch {}
        }
        1 { $base.Status=1; $base.Message='Could not load the image:'+"`r`n"+$ImagePath }
        2 { $base.Status=2; $base.Message='The cut image could not be saved:'+"`r`n"+$outPath }
        3 { $base.Status=3; $base.Message='This cut needs a FLAT background: only '+$flat+'% of the image border matches one dominant color ('+$bgTxt+').'+"`r`n"+'Photos and busy scenes cannot be cut this way - the result would be mangled.'+"`r`n"+'Tip: generate the subject against a plain, even background (or compose one in the Layout editor), then cut.' }
        4 { $base.Status=4; $base.Message='No clean background to cut: only '+$r[6]+' px ('+$cutPct+'%) matched the border color.'+"`r`n"+'If the subject fills the frame, there is nothing to remove.' }
        default { $base.Message='Cut failed (unknown status).' }
    }
    return $base
}

function Get-SgOrphanSidecars([string]$ImagePath) {
    # Sidecar files whose picture no longer exists: they appear when a
    # picture is RENAMED or MOVED outside Sootglass (the sidecar is named after
    # the picture), or when a picture was deleted by hand. Only Sootglass's own
    # sidecars are considered; the sidecar matching THIS image is skipped.
    $result = New-Object System.Collections.ArrayList
    $dir = [System.IO.Path]::GetDirectoryName([string]$ImagePath)
    if ([string]::IsNullOrEmpty($dir) -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return $result.ToArray() }
    $imgName = [System.IO.Path]::GetFileNameWithoutExtension([string]$ImagePath)
    $seen = @{}
    foreach ($loc in @((Join-Path $dir 'metadata'), $dir)) {
        if (-not (Test-Path -LiteralPath $loc -PathType Container)) { continue }
        foreach ($js in @(Get-ChildItem -LiteralPath $loc -Filter 'MOSS_*.json' -File -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath $loc -Filter 'Sootglass_*.json' -File -ErrorAction SilentlyContinue)) {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($js.Name)
            if ($base -eq $imgName -or $seen.ContainsKey($js.Name)) { continue }
            $seen[$js.Name] = $true
            $imgCandidate = Join-Path $dir ($base + '.png')
            if (-not (Test-Path -LiteralPath $imgCandidate -PathType Leaf)) { [void]$result.Add($js.FullName) }
        }
    }
    # Return the ELEMENTS (not a wrapped collection): an empty list then
    # collapses to no output, so @(Get-SgOrphanSidecars ...) in the caller
    # yields Count 0 for 'no orphans' - with 'return ,$result' the empty
    # ArrayList arrived as ONE item and made Count always >= 1, which fired
    # the adoption offer on every sidecar adoption even for images WITH a sidecar.
    return $result.ToArray()
}

# v0.3.1: orphaned-sidecar adoption offer was REMOVED. The function
# Approve-SgSidecarAdoption had zero callers (dead code since v0.2.13).
# Get-SgOrphanSidecars stays: it is still used for diagnostics.

# v0.3.1: script-scoped summary updater for the Model files dialog.
# The old nested function was invisible to the browse-button closures
# (GetNewClosure) - cancelling the file picker crashed the app.
function Update-SgDlgSummaryBoxes($Boxes,$SummaryLabel) {
    $check=@((Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)))
    foreach($k in @('DiffusionModelPath','LlmPath','VaePath','TokenizerPath')){ $check+=(Get-AbsoluteAppPath ([string]$Boxes[$k].Text)) }
    $missing=@($check | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
    if($missing.Count -eq 0){ $SummaryLabel.Text='All 5 engine/model files found.'; $SummaryLabel.ForeColor=[System.Drawing.Color]::FromArgb(125,205,164) }
    else { $SummaryLabel.Text=('{0} of 5 engine/model file(s) not found.' -f $missing.Count); $SummaryLabel.ForeColor=[System.Drawing.Color]::FromArgb(224,138,138) }
}

# v0.3.1: remember the generator window position. Before this, closing the
# generator for the Hardware / Setup round-trip (Options -> Hardware / Setup
# closes the generator and a new setup process opens) restarted the window
# CenterScreen on the PRIMARY monitor - the window 'teleported' away from
# where the user had it (e.g. a secondary portrait monitor).
function Save-SgWindowBounds($form) {
    try {
        $max = ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Maximized)
        $b = if ($max) { $form.RestoreBounds } else { $form.Bounds }
        $script:Settings.WindowBounds = ('{0},{1},{2},{3}' -f [int]$b.X,[int]$b.Y,[int]$b.Width,[int]$b.Height)
        $script:Settings.WindowMaximized = [bool]$max
        Save-Settings | Out-Null
    } catch { try { [void](Write-SgErrorLog 'Save window bounds failed' ($_.Exception.Message)) } catch {} }
}
function Restore-SgWindowBounds($form) {
    $raw = [string]$script:Settings.WindowBounds
    if (-not $raw) {
        # v0.3.12: fresh install (no saved window yet) starts at the SMALLEST
        # size the UI supports - the same size users get by shrinking to the
        # minimum - instead of the large design size.
        try { $form.Size = $form.MinimumSize } catch {}
        return
    }
    $p = $raw -split ','
    if ($p.Count -ne 4) { return }
    $x=0;$y=0;$w=0;$h=0
    if (-not ([int]::TryParse($p[0],[ref]$x))) { return }
    if (-not ([int]::TryParse($p[1],[ref]$y))) { return }
    if (-not ([int]::TryParse($p[2],[ref]$w))) { return }
    if (-not ([int]::TryParse($p[3],[ref]$h))) { return }
    if ($w -lt 400 -or $h -lt 300) { return }
    # Restore only onto the working area (taskbars/docked bars excluded) and
    # clamp both size and position so a stale saved rectangle cannot spill
    # onto another monitor.
    $targetScreen=$null; $bestArea=0
    foreach($s in [System.Windows.Forms.Screen]::AllScreens){
        $r=$s.WorkingArea
        $iw=[Math]::Max(0,[Math]::Min($x+$w,$r.Right)-[Math]::Max($x,$r.Left))
        $ih=[Math]::Max(0,[Math]::Min($y+$h,$r.Bottom)-[Math]::Max($y,$r.Top))
        $area=$iw*$ih
        if($area -gt $bestArea){$bestArea=$area;$targetScreen=$s}
    }
    if(-not $targetScreen){return}
    $wa=$targetScreen.WorkingArea
    $w=[Math]::Min($w,[Math]::Max(400,$wa.Width))
    $h=[Math]::Min($h,[Math]::Max(300,$wa.Height))
    $x=[Math]::Max($wa.Left,[Math]::Min($x,$wa.Right-$w))
    $y=[Math]::Max($wa.Top,[Math]::Min($y,$wa.Bottom-$h))
    $form.StartPosition = 'Manual'
    $form.Location = New-Object System.Drawing.Point($x,$y)
    $form.Size = New-Object System.Drawing.Size($w,$h)
    if ([bool]$script:Settings.WindowMaximized) {
        # Maximize AFTER the first show: the Location above decides which
        # screen the maximized state lands on.
        $form.Add_Shown({ try { $this.WindowState = [System.Windows.Forms.FormWindowState]::Maximized } catch {} })
    }
}

function Test-SgPngValid([string]$ImagePath) {
    # True only when the file exists AND is a complete, decodable PNG.
    # Guards against truncated writes (disk full, power loss, antivirus
    # interference): the engine 'creates' the file, but a half-written PNG
    # is not a picture - it must never enter the generated-files list.
    try {
        if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) { return $false }
        $bytes = [System.IO.File]::ReadAllBytes($ImagePath)
        if ($bytes.Length -lt 33) { return $false }
        if ($bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50 -or $bytes[2] -ne 0x4E -or $bytes[3] -ne 0x47) { return $false }
        $t = $bytes.Length
        # PNG ends with the IEND chunk: 4 zero length bytes + 'IEND' + 4-byte CRC.
        if (-not ($bytes[$t-8] -eq 0x49 -and $bytes[$t-7] -eq 0x45 -and $bytes[$t-6] -eq 0x4E -and $bytes[$t-5] -eq 0x44)) { return $false }
        $ms = New-Object System.IO.MemoryStream (,$bytes)
        try {
            $img = [System.Drawing.Image]::FromStream($ms)
            try { return ($img.Width -gt 0 -and $img.Height -gt 0) } finally { $img.Dispose() }
        } finally { $ms.Dispose() }
    } catch { return $false }
}

function Write-SgErrorLog([string]$Title,[string]$Body) {
    # Always keep a local copy, even if later uploading fails or the PC is offline.
    try {
        $logDir = Join-Path $script:AppRoot 'logs'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $file = Join-Path $logDir ('error-' + (Get-Date -Format 'yyyyMMdd_HHmmss.fff') + '.txt')
        ("$Title`r`n$Body") | Set-Content -LiteralPath $file -Encoding UTF8
        # v0.3.45: keep logs bounded - the newest 20 error logs stay, like run logs.
        # v0.3.46 fix (2026-11-27): same newest-first pruning fix as Write-SgRunLog.
        $oldErr = Get-ChildItem -LiteralPath $logDir -Filter 'error-*.txt' -File -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -Skip 20
        foreach ($staleE in $oldErr) { Remove-Item -LiteralPath $staleE.FullName -Force -ErrorAction SilentlyContinue }
        return $file
    } catch { return $null }
}

# v0.3.44: every generation's raw engine output is kept in logs\run-*.txt
# (successes and failures alike). The pre-flight VRAM check mines these for
# the engine's own 'tracked weights' figure - how much VRAM the SAME model
# pair actually occupied in a past run - which is far more accurate than the
# on-disk file-size estimate (convrot/int8 conversion, skipped tensors and
# LoRA patches change what really lands in VRAM). Oldest run logs are pruned
# to keep the folder bounded.
function Write-SgRunLog([string]$Stdout,[string]$Stderr,[string]$CommandLine='') {
    # v0.3.46: failures used to be SILENT (catch -> $null) - run logs stopped
    # appearing after 2026-11-26 20:25 with no trace, which blinded every
    # engine-args diagnosis after that. Failures now write an error log.
    $logDir = Join-Path $script:AppRoot 'logs'
    try {
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $file = Join-Path $logDir ('run-' + (Get-Date -Format 'yyyyMMdd_HHmmss.fff') + '.txt')
        $cmdText=''
        if(-not [string]::IsNullOrWhiteSpace($CommandLine)){ $cmdText=("--- COMMAND LINE ---`r`n"+$CommandLine+"`r`n`r`n") }
        ("$cmdText" + "--- STDOUT ---`r`n$Stdout`r`n--- STDERR ---`r`n$Stderr") | Set-Content -LiteralPath $file -Encoding UTF8
        # v0.3.46 fix (2026-11-27, live-verified bug): the old pruning did 'Sort-Object Name | Select-Object -Skip 20' -
        # -Skip returns everything AFTER the first 20, i.e. the NEWEST files,
        # and those were deleted: every fresh run log was instantly pruned
        # while the oldest 20 stayed forever (why no run log appeared after
        # 2026-11-26 20:25 despite generations running). Delete the OLDEST:
        # sort newest-first, skip the newest 20, remove the rest.
        $old = Get-ChildItem -LiteralPath $logDir -Filter 'run-*.txt' -File -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -Skip 20
        foreach ($stale in $old) { Remove-Item -LiteralPath $stale.FullName -Force -ErrorAction SilentlyContinue }
        return $file
    } catch {
        try { [void](Write-SgErrorLog 'Run-log write FAILED' ("dir=$logDir`r`n" + $_.Exception.GetType().FullName + ': ' + $_.Exception.Message)) } catch {}
        return $null
    }
}

# v0.3.46 fix (2026-11-27, user report): the pre-flight VRAM warning fired
# before EVERY generation on a 12 GB card because the quantized model pair
# (~12.2 GB tracked weights) never fits free VRAM + margin on paper - yet
# those same runs completed fine: the engine streams weights through its
# own VRAM budget / VMM instead of pinning them all, so the render size
# does not change the weight figure at all. This helper looks for PROOF
# in logs\run-*.txt: a past run that loaded all the given model files AND
# finished successfully ('save result image ... (success)' + 'images
# saved'). When found, the pre-flight skips its warning; the post-run OOM
# detection stays as the safety net for genuinely too-big configurations.
function Test-SgModelPairProven([string[]]$ModelLeafNames, [string[]]$LoraLeafNames = @()) {
    try {
        $logDir = Join-Path $script:AppRoot 'logs'
        if (-not (Test-Path -LiteralPath $logDir)) { return $false }
        if (@($ModelLeafNames | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -eq 0) { return $false }
        $candidates = @(Get-ChildItem -LiteralPath $logDir -Filter 'run-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 12)
        foreach ($lg in $candidates) {
            try {
                if ($lg.Length -gt 4MB) { continue }
                $text = [System.IO.File]::ReadAllText($lg.FullName)
                $allLoaded = $true
                foreach ($leaf in $ModelLeafNames) {
                    # v0.3.53: require a name boundary - plain Contains()
                    # matched 'v1.safetensors' inside 'pro-v1.safetensors' and
                    # 'proven' a model that never loaded (VRAM warning lost).
                    if ([string]::IsNullOrWhiteSpace($leaf) -or -not ([regex]::IsMatch($text, ('(?<![A-Za-z0-9_\-])' + [regex]::Escape($leaf))))) { $allLoaded = $false; break }
                }
                if (-not $allLoaded) { continue }
                # v0.3.47 (live 2026-11-28): a past run WITHOUT LoRAs does not
                # prove that the same models plus a selected LoRA will fit - the
                # LoRA's own graph buffers are extra (the user's 297 MB edit LoRA
                # needed ~1.9 GB and killed an 8-image batch). When LoRAs are
                # selected, only a successful run that ACTUALLY LOADED those
                # LoRA files counts as proof.
                $allLorasLoaded = $true
                foreach ($loraLeaf in $LoraLeafNames) {
                    if ([string]::IsNullOrWhiteSpace($loraLeaf)) { continue }
                    if ($text -notmatch ('lora_file_path = [^' + [char]13 + [char]10 + ']*' + [regex]::Escape($loraLeaf))) { $allLorasLoaded = $false; break }
                }
                if (-not $allLorasLoaded) { continue }
                if ($text.Contains('(success)') -and $text.Contains('images saved')) { return $true }
            } catch { continue }
        }
    } catch {}
    return $false
}

# v0.3.47: resolve exactly the LoRAs the run path will send to the engine.
# The generation path skips unusable stems, out-of-range strengths, missing
# files and broken safetensors files; the memory estimate must do the same or
# it would warn about LoRAs that are not used (or miss the ones that are).
function Get-SgActiveLoraInfo {
    $fileList = @()
    $bytes = [long]0
    try {
        $loraDir = Ensure-SgLoraDir
        if ($loraDir) {
            foreach ($entry in ([string]$script:Settings.LoraSelection -split '\|')) {
                if ($entry -notmatch '^([^:]+):(.+)$') { continue }
                $stem = $Matches[1].Trim(); $val = 0.0
                if (-not $stem -or $stem -match '[<>\r\n]') { continue }
                if (-not [double]::TryParse(([string]$Matches[2]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$val)) { continue }
                if ($val -le 0 -or $val -gt 1.5) { continue }
                $path = Join-Path $loraDir ($stem + '.safetensors')
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
                try { if (-not (Test-SgLoraFileValid $path)) { continue } } catch { continue }
                $fileList += ($stem + '.safetensors')
                try { $bytes += [long](Get-Item -LiteralPath $path).Length } catch {}
            }
        }
    } catch {}
    return [pscustomobject]@{ Files = @($fileList); Bytes = [long]$bytes; Count = [int]$fileList.Count }
}

# v0.3.47 (live 2026-11-28): a 297 MB rank-64 edit LoRA needed ~1.9 GB of
# weight-prep memory when the engine merged it into the weights immediately;
# that is what killed the 12 GB batch. The same LoRA applies layer-by-layer
# with --lora-apply-mode at_runtime and fits, at a modest speed cost. Pick the
# mode here so the run path and the pre-flight agree. 'at_runtime' is the
# safe path when weights stay on the GPU; an explicit setting wins.
function Get-SgLoraApplyMode {
    $requested = [string]$script:Settings.LoraApplyMode
    if ($requested -eq 'immediately' -or $requested -eq 'at_runtime') { return $requested }
    return 'at_runtime'
}

# v0.3.46 blend-tools: compiled C# for the keep-region restore (a pure-PS
# feather pass over ~1M pixels would take seconds). Compiled lazily, once
# per process, cached in $script:SgBlendTools.
function Get-SgBlendTools {
    if(-not $script:SgBlendTools){
        try {
            $script:SgBlendTools=Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
namespace SgBlend {
    public static class Tools {
        // Keep-region restore with a FEATHERED boundary: alpha = the mask
        // (white = repaint) blurred by two box passes of radius 'feather'.
        // Deep keep region: alpha 0 -> init pixels bit-exact. Boundary:
        // partial blend -> the engine's smooth hairline transition is kept
        // instead of a hard pixel cut (user report: 'looked near perfect in
        // preview, then it got worse at the very end' - that WAS the hard
        // cut of the old restore). Deep repaint: alpha 1 -> engine output.
        // v0.3.46: keepBias scales how much of the ORIGINAL survives in the
        // keep region: 1.0 = pixel-exact (Full), 0.85 = mostly original with
        // a touch of engine grain/lighting (Soft - kills the 'collage swap'
        // feel), 0.0 = pure engine output (Off).
        public static int BlendKeep(Bitmap outBmp, Bitmap initBmp, Bitmap maskBmp, int feather, float keepBias) {
            int w=outBmp.Width, h=outBmp.Height;
            if(initBmp.Width!=w||initBmp.Height!=h||maskBmp.Width!=w||maskBmp.Height!=h) return -1;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData od=outBmp.LockBits(r,ImageLockMode.ReadWrite,PixelFormat.Format32bppArgb);
            BitmapData id=initBmp.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            BitmapData md=maskBmp.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            try {
                int stride=Math.Abs(od.Stride); int len=stride*h;
                byte[] o=new byte[len]; byte[] ib=new byte[len]; byte[] m=new byte[len];
                Marshal.Copy(od.Scan0,o,0,len); Marshal.Copy(id.Scan0,ib,0,len); Marshal.Copy(md.Scan0,m,0,len);
                float[] a=new float[w*h];
                for(int p=0,y=0;y<h;y++){ for(int x=0;x<w;x++,p++){ a[p]=m[y*stride+x*4]/255f; } }
                if(feather>0){
                    int rad=Math.Min(64,Math.Max(1,feather)); float[] tmpA=new float[w*h];
                    for(int y=0;y<h;y++){
                        int row=y*w; float sum=0;
                        for(int k=-rad;k<=rad;k++){ int xx=k<0?0:(k>=w?w-1:k); sum+=a[row+xx]; }
                        for(int x=0;x<w;x++){
                            tmpA[row+x]=sum/(2*rad+1);
                            int xAdd=x+rad+1>=w?w-1:x+rad+1; int xSub=x-rad<0?0:x-rad;
                            sum+=a[row+xAdd]-a[row+xSub];
                        }
                    }
                    for(int x=0;x<w;x++){
                        float sum=0;
                        for(int k=-rad;k<=rad;k++){ int yy=k<0?0:(k>=h?h-1:k); sum+=tmpA[yy*w+x]; }
                        for(int y=0;y<h;y++){
                            a[y*w+x]=sum/(2*rad+1);
                            int yAdd=y+rad+1>=h?h-1:y+rad+1; int ySub=y-rad<0?0:y-rad;
                            sum+=tmpA[yAdd*w+x]-tmpA[ySub*w+x];
                        }
                    }
                }
                // v0.3.46 fix (user: 'wider neck/face + a line of pink where it
                // got stretched'): the blurred alpha leaked the engine's pink
                // silhouette up to ~30 px INTO the keep region. Squaring the
                // ramp keeps the deep keep 100% init, drops the boundary leak
                // to a few %, and lets the blend happen mostly INSIDE the
                // painted region where the colors are the same anyway.
                for(int p=0;p<w*h;p++){ a[p]=a[p]*a[p]; }
                int touched=0;
                float kb=keepBias; if(kb<0f) kb=0f; if(kb>1f) kb=1f;
                for(int p=0,y=0;y<h;y++){
                    int row=y*stride;
                    for(int x=0;x<w;x++,p++){
                        float alpha=a[p];
                        if(alpha>=0.999f) continue;
                        int bi=row+x*4;
                        if(alpha<=0.001f){ float ks=kb; o[bi]=(byte)Math.Round(ib[bi]*ks+o[bi]*(1f-ks)); o[bi+1]=(byte)Math.Round(ib[bi+1]*ks+o[bi+1]*(1f-ks)); o[bi+2]=(byte)Math.Round(ib[bi+2]*ks+o[bi+2]*(1f-ks)); touched++; continue; }
                        // v0.3.52 (audit HIGH): keepBias used to simply MULTIPLY the
                        // kept pixels by kb (0.85) - Soft mode DARKENED the kept face
                        // by 15% instead of mixing 15% engine grain in ('85% original
                        // + 15% engine'). The weights now sum to 1: init share =
                        // (1-alpha)*kb, engine share = the rest. Full (kb=1) is
                        // bit-for-bit identical to the old behavior.
                        float initShare=(1f-alpha)*kb;
                        o[bi]=(byte)Math.Round(o[bi]*(1f-initShare)+ib[bi]*initShare);
                        o[bi+1]=(byte)Math.Round(o[bi+1]*(1f-initShare)+ib[bi+1]*initShare);
                        o[bi+2]=(byte)Math.Round(o[bi+2]*(1f-initShare)+ib[bi+2]*initShare);
                        touched++;
                    }
                }
                Marshal.Copy(o,0,od.Scan0,len);
                return touched;
            } finally { outBmp.UnlockBits(od); initBmp.UnlockBits(id); maskBmp.UnlockBits(md); }
        }
    }
}
'@ -ReferencedAssemblies 'System.Drawing' -PassThru
        } catch { $script:SgBlendTools=$null; Show-SgHelperBlocked 'blending a mask' }
    }
    return $script:SgBlendTools
}

# v0.3.46 (user: 'transparent background - worth keeping in sg?'): the
# engine CANNOT generate alpha (the VAE decodes RGB only), so transparency
# ships as an HONEST post-process instead: cut the FLAT background out of
# a finished PNG. Compiled once per process, cached in $script:SgCutTools.
# Algorithm (pixel-scan verified on real generator output 2026-11-27):
#   1. dominant border color (5-bit-quantized histogram over the perimeter)
#   2. flatness guard: >=92% of border pixels must match it (max-channel
#      tolerance) - photos/busy scenes are REFUSED, never mangled
#   3. flood fill from the border pixels (connectivity, same tolerance)
#   4. distance map (BFS from the bg region over ALL pixels) drives the
#      antialiased edge ramp: pixels within 2 steps of bg get least-squares
#      alpha against a nearby interior color sample, then DE-FRINGE (true
#      foreground color recovered from the bg blend - no white halo)
#   5. canvas-cropped edges stay OPAQUE: a crop is not an object edge
#      (bug found live on icons whose tile touches the frame)
function Get-SgCutTools {
    if(-not $script:SgCutTools){
        try {
            $script:SgCutTools=@(Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
namespace SgCut {
    public static class Tools {
        // Honest transparent-background cut (v0.3.46). The engine cannot
        // generate alpha (VAE decodes RGB only), so this CUTS the flat
        // background of a finished PNG. Returns long[]:
        // [0]status [1]w [2]h [3]bgArgb [4]borderTotal [5]borderMatched
        // [6]bgCount [7]bandCount
        // status: 0=ok(saved) 1=load fail 2=save fail 3=border not flat
        //         4=nothing to cut (<0.5% of the canvas)
        // v0.3.46 (live-verified): the dominant BORDER color can be the
        // SUBJECT when it crosses the canvas edge (icon tiles do) - so the
        // top-3 border colors are each tried and the candidate whose flood
        // removes the most pixels wins. Subject-cropped icons cut cleanly.
        static bool Near(byte[] px, int o, int tol, int rr, int gg, int bb) {
            int dr=px[o]-rr; if(dr<0)dr=-dr;
            int dg=px[o+1]-gg; if(dg<0)dg=-dg;
            int db2=px[o+2]-bb; if(db2<0)db2=-db2;
            int m=dr; if(dg>m)m=dg; if(db2>m)m=db2;
            return m<=tol;
        }
        static long Flood(byte[] px, int w, int h, int stride, int tol, int rr, int gg, int bb, sbyte[] mark) {
            for(int i=0;i<w*h;i++) mark[i]=0;
            Queue<int> q=new Queue<int>();
            for(int x=0;x<w;x++){ TrySeed(px,w,h,stride,tol,rr,gg,bb,mark,q,x,0); TrySeed(px,w,h,stride,tol,rr,gg,bb,mark,q,x,h-1); }
            for(int y=1;y<h-1;y++){ TrySeed(px,w,h,stride,tol,rr,gg,bb,mark,q,0,y); TrySeed(px,w,h,stride,tol,rr,gg,bb,mark,q,w-1,y); }
            long cnt=0;
            while(q.Count>0){
                int i=q.Dequeue(); cnt++;
                int x=i%w,y=i/w;
                if(x>0&&mark[i-1]==0&&Near(px,y*stride+(x-1)*4,tol,rr,gg,bb)){ mark[i-1]=1; q.Enqueue(i-1); }
                if(x<w-1&&mark[i+1]==0&&Near(px,y*stride+(x+1)*4,tol,rr,gg,bb)){ mark[i+1]=1; q.Enqueue(i+1); }
                if(y>0&&mark[i-w]==0&&Near(px,(y-1)*stride+x*4,tol,rr,gg,bb)){ mark[i-w]=1; q.Enqueue(i-w); }
                if(y<h-1&&mark[i+w]==0&&Near(px,(y+1)*stride+x*4,tol,rr,gg,bb)){ mark[i+w]=1; q.Enqueue(i+w); }
            }
            return cnt;
        }
        static void TrySeed(byte[] px, int w, int h, int stride, int tol, int rr, int gg, int bb, sbyte[] mark, Queue<int> q, int x, int y) {
            int i=y*w+x;
            if(mark[i]!=0||!Near(px,y*stride+x*4,tol,rr,gg,bb)) return;
            mark[i]=1; q.Enqueue(i);
        }
        static void AddBorder(Dictionary<int,long[]> hist, byte[] px, int x, int y, int stride) {
            int o=y*stride+x*4; int key=((px[o]>>3)<<10)|((px[o+1]>>3)<<5)|(px[o+2]>>3);
            long[] e; if(!hist.TryGetValue(key,out e)){ e=new long[4]; hist[key]=e; }
            e[0]++; e[1]+=px[o]; e[2]+=px[o+1]; e[3]+=px[o+2];
        }
        public static long[] CutFile(string src, string dst, int tol) {
            long[] r=new long[8];
            Bitmap bmp=null;
            try { bmp=new Bitmap(src); } catch { r[0]=1; return r; }
            try {
                if(bmp.PixelFormat!=PixelFormat.Format32bppArgb){
                    Bitmap nb=new Bitmap(bmp.Width,bmp.Height,PixelFormat.Format32bppArgb);
                    using(Graphics g=Graphics.FromImage(nb)){ g.DrawImage(bmp,0,0,bmp.Width,bmp.Height); }
                    bmp.Dispose(); bmp=nb;
                }
                int w=bmp.Width,h=bmp.Height; r[1]=w; r[2]=h;
                BitmapData d=bmp.LockBits(new Rectangle(0,0,w,h),ImageLockMode.ReadWrite,PixelFormat.Format32bppArgb);
                int stride=Math.Abs(d.Stride);
                try {
                    int len=stride*h;
                    byte[] px=new byte[len];
                    Marshal.Copy(d.Scan0,px,0,len);
                    Dictionary<int,long[]> hist=new Dictionary<int,long[]>();
                    for(int x=0;x<w;x++){ AddBorder(hist,px,x,0,stride); AddBorder(hist,px,x,h-1,stride); }
                    for(int y=1;y<h-1;y++){ AddBorder(hist,px,0,y,stride); AddBorder(hist,px,w-1,y,stride); }
                    long all=0; foreach(KeyValuePair<int,long[]> kv in hist){ all+=kv.Value[0]; }
                    if(all==0){ r[0]=4; return r; }
                    r[4]=all;
                    List<long[]> cands=new List<long[]>();
                    foreach(KeyValuePair<int,long[]> kv in hist){ cands.Add(new long[]{kv.Key,kv.Value[0]}); }
                    cands.Sort(delegate(long[] a,long[] b){ return b[1].CompareTo(a[1]); });
                    int takeN=Math.Min(3,cands.Count);
                    sbyte[] bestMark=null; long bestBg=-1; long bestMatched=0; int bR=0,bG=0,bB=0; int bestCorners=0;
                    sbyte[] mk=new sbyte[w*h];
                    for(int ci=0;ci<takeN;ci++){
                        long[] be=hist[(int)cands[ci][0]];
                        int tr=(int)(be[1]/be[0]), tg=(int)(be[2]/be[0]), tb=(int)(be[3]/be[0]);
                        int m=0;
                        for(int x=0;x<w;x++){ if(Near(px,x*4,tol,tr,tg,tb))m++; if(Near(px,(h-1)*stride+x*4,tol,tr,tg,tb))m++; }
                        for(int y=1;y<h-1;y++){ if(Near(px,y*stride,tol,tr,tg,tb))m++; if(Near(px,y*stride+(w-1)*4,tol,tr,tg,tb))m++; }

                        long cnt=Flood(px,w,h,stride,tol,tr,tg,tb,mk);
                        if(cnt*1000<(long)w*h*5) continue;
                        // the real background almost always touches a canvas
                        // corner; a subject color that reaches the border but
                        // not the corners must not win (live-verified on the
                        // icon tiles, where the tile crosses the edge).
                        int corners=(mk[0]!=0?1:0)+(mk[w-1]!=0?1:0)+(mk[(h-1)*w]!=0?1:0)+(mk[w*h-1]!=0?1:0);
                        if(corners>bestCorners||(corners==bestCorners&&cnt>bestBg)){
                            bestCorners=corners; bestBg=cnt; bestMatched=m; bR=tr; bG=tg; bB=tb; bestMark=mk; mk=new sbyte[w*h];
                        }
                    }
                    if(bestMark==null){ r[0]=4; return r; }
                    r[3]=255L*16777216L+(long)bR*65536L+(long)bG*256L+(long)bB;
                    r[5]=bestMatched; r[6]=bestBg;

                    int[] dist2=new int[w*h];
                    Queue<int> q2=new Queue<int>();
                    for(int i=0;i<w*h;i++){ if(bestMark[i]!=0){ dist2[i]=1; q2.Enqueue(i); } }
                    while(q2.Count>0){
                        int i=q2.Dequeue(); int x=i%w,y=i/w; int nd=dist2[i]+1;
                        if(x>0&&dist2[i-1]==0){ dist2[i-1]=nd; q2.Enqueue(i-1); }
                        if(x<w-1&&dist2[i+1]==0){ dist2[i+1]=nd; q2.Enqueue(i+1); }
                        if(y>0&&dist2[i-w]==0){ dist2[i-w]=nd; q2.Enqueue(i-w); }
                        if(y<h-1&&dist2[i+w]==0){ dist2[i+w]=nd; q2.Enqueue(i+w); }
                    }
                    long bandCount=0;
                    for(int y=0;y<h;y++) for(int x=0;x<w;x++){
                        int i=y*w+x;
                        if(bestMark[i]!=0){ px[y*stride+x*4+3]=0; continue; }
                        if(dist2[i]>2||dist2[i]==0) continue;
                        bandCount++;
                        int o=y*stride+x*4;
                        int pr=px[o],pg=px[o+1],pb=px[o+2];
                        int fr=-1,fgc=-1,fb=-1;
                        for(int rad=1;rad<=3&&fr<0;rad++){
                            for(int dy=-rad;dy<=rad&&fr<0;dy++) for(int dx=-rad;dx<=rad;dx++){
                                if(Math.Max(Math.Abs(dx),Math.Abs(dy))!=rad) continue;
                                int nx=x+dx,ny=y+dy;
                                if(nx<0||ny<0||nx>=w||ny>=h) continue;
                                int j=ny*w+nx;
                                if(bestMark[j]==0&&dist2[j]>=3){ int o2=ny*stride+nx*4; fr=px[o2]; fgc=px[o2+1]; fb=px[o2+2]; break; }
                            }
                        }
                        double a;
                        if(fr<0){ a=1.0; }
                        else {
                            int vr=fr-bR,vg=fgc-bG,vb=fb-bB;
                            double vv=(double)vr*vr+(double)vg*vg+(double)vb*vb;
                            if(vv<1.0){ a=1.0; }
                            else {
                                double dp=(double)(pr-bR)*vr+(double)(pg-bG)*vg+(double)(pb-bB)*vb;
                                a=dp/vv; if(a<0)a=0; if(a>1)a=1;
                            }
                        }
                        byte ab=(byte)Math.Round(a*255.0);
                        px[o+3]=ab;
                        if(ab>0&&ab<255){
                            double t;
                            t=bR+((double)pr-bR)/a; px[o]=(byte)(t<0?0:(t>255?255:Math.Round(t)));
                            t=bG+((double)pg-bG)/a; px[o+1]=(byte)(t<0?0:(t>255?255:Math.Round(t)));
                            t=bB+((double)pb-bB)/a; px[o+2]=(byte)(t<0?0:(t>255?255:Math.Round(t)));
                        }
                    }
                    r[7]=bandCount;
                    Marshal.Copy(px,0,d.Scan0,len);
                } finally { bmp.UnlockBits(d); }
                bmp.Save(dst,System.Drawing.Imaging.ImageFormat.Png);
                r[0]=0;
                return r;
            } catch { try { r[0]=2; } catch {} return r; }
            finally { if(bmp!=null) bmp.Dispose(); }
        }
    }
}
'@ -ReferencedAssemblies 'System.Drawing' -PassThru)[0]
        } catch { $script:SgCutTools=$null; Show-SgHelperBlocked 'cutting a background' }
    }
    return $script:SgCutTools
}

# v0.3.46 (CLI verification 2026-11-27, delegated engine test): the
# engine's masked inpaint does NOT keep the black (keep) region bit-exact -
# every run carries a small global deviation (VAE encode->decode roundtrip,
# ~+/-7-30 levels on ~99% of keep pixels) and diffusion bleed into the keep
# region grows with strength (at 1.0 the kept face was re-rendered). The
# app promises a pixel-exact keep, so after a successful masked run the
# BLACK pixels of the mask are composited back from the init image in
# pixel space - FEATHERED at the boundary (16 px ramp) so the engine's
# smooth edge transition survives (user report: the hard cut made the
# finished image worse than the live preview showed).
function Restore-SgMaskedKeepRegion([string]$OutFile,[string]$InitFile,[string]$MaskFile) {
    # v0.3.46 (user: 'im happy, then arrrghhh'): the keep restore is now a
    # CHOICE - Settings.KeepRestore:
    #   'Full' (default)  = pixel-exact face, feathered 16 px boundary
    #   'Soft'            = 85% original + 15% engine grain/lighting in the
    #                       keep region - harmonizes the collage-swap feel
    #   'Off'             = ship the engine output untouched (no last-step
    #                       change at all; engine bleed stays in the face)
    try {
        if(-not (Test-Path -LiteralPath $OutFile) -or -not (Test-Path -LiteralPath $InitFile) -or -not (Test-Path -LiteralPath $MaskFile)){ return $false }
        $krMode='Full'
        if($script:Settings.Contains('KeepRestore')){ $krMode=[string]$script:Settings.KeepRestore }
        if($krMode -eq 'Off'){
            return $false
        }
        $krBias=1.0
        if($krMode -eq 'Soft'){ $krBias=0.85 }
        $toolsB=Get-SgBlendTools
        if(-not $toolsB){ return $false }
        # The OUT bitmap is loaded through a MemoryStream: a Bitmap created
        # from a file path LOCKS that file until dispose, and the classic
        # GDI+ failure ('generic error') hits when saving back to the same
        # path. A stream-backed image has no file lock.
        $outStream=New-Object System.IO.MemoryStream -ArgumentList (,[byte[]][System.IO.File]::ReadAllBytes($OutFile))
        $outB=[System.Drawing.Image]::FromStream($outStream)
        $initB=New-Object System.Drawing.Bitmap $InitFile
        $maskB=New-Object System.Drawing.Bitmap $MaskFile
        try {
            $touchedB=[SgBlend.Tools]::BlendKeep($outB,$initB,$maskB,16,[float]$krBias)
            if($touchedB -lt 0){ return $false }
            $outB.Save($OutFile,[System.Drawing.Imaging.ImageFormat]::Png)
            return ($touchedB -gt 0)
        } finally { $outB.Dispose(); $outStream.Dispose(); $initB.Dispose(); $maskB.Dispose() }
    } catch { return $false }
}

function Get-SgTrackedWeightsMB([string[]]$ModelLeafNames) {
    # Returns the highest 'tracked weights' value (MB) from the most recent
    # past run log that loaded ALL of the given model files, or 0 when no
    # matching log exists. Scans run-*.txt first (newest to oldest, capped),
    # then error-*.txt so existing failure history still contributes.
    try {
        $logDir = Join-Path $script:AppRoot 'logs'
        if (-not (Test-Path -LiteralPath $logDir)) { return 0 }
        $candidates = @()
        $candidates += @(Get-ChildItem -LiteralPath $logDir -Filter 'run-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 12)
        $candidates += @(Get-ChildItem -LiteralPath $logDir -Filter 'error-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 12)
        foreach ($lg in $candidates) {
            try {
                if ($lg.Length -gt 4MB) { continue }
                $text = [System.IO.File]::ReadAllText($lg.FullName)
                $allLoaded = $true
                foreach ($leaf in $ModelLeafNames) {
                    # v0.3.53: require a name boundary - plain Contains()
                    # matched 'v1.safetensors' inside 'pro-v1.safetensors' and
                    # 'proven' a model that never loaded (VRAM warning lost).
                    if ([string]::IsNullOrWhiteSpace($leaf) -or -not ([regex]::IsMatch($text, ('(?<![A-Za-z0-9_\-])' + [regex]::Escape($leaf))))) { $allLoaded = $false; break }
                }
                if (-not $allLoaded) { continue }
                $m = [regex]::Matches($text, 'tracked weights\s+([0-9.]+)\s*MB')
                if ($m.Count -gt 0) {
                    $v = 0.0
                    if ([double]::TryParse($m[$m.Count - 1].Groups[1].Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) {
                        return [Math]::Round($v)
                    }
                }
            } catch { continue }
        }
    } catch {}
    return 0
}

function Get-AbsoluteAppPath([string]$value) {
    if ([string]::IsNullOrWhiteSpace($value)) { return '' }
    # v0.3.53: GetFullPath throws a terminating exception on invalid path
    # characters (a typo'd setting used to take down whole call chains).
    # Return the raw value instead - downstream Test-Path then simply
    # reports 'not found' instead of crashing the caller.
    try {
        if ([System.IO.Path]::IsPathRooted($value)) { return [System.IO.Path]::GetFullPath($value) }
        return [System.IO.Path]::GetFullPath((Join-Path $script:AppRoot $value))
    } catch { return $value }
}
function Format-SgModelSize([object]$Value,[int]$Digits=2) {
    $bytes=[int64]0
    if ($null -eq $Value -or -not [int64]::TryParse([string]$Value,[System.Globalization.NumberStyles]::Integer,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$bytes) -or $bytes -lt 0) {
        return 'size unavailable'
    }
    if ($bytes -lt 1073741824) {
        return ([Math]::Round($bytes/1048576.0,$Digits).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' MB')
    }
    $gigabytes=$bytes/1073741824.0
    return ([Math]::Round($gigabytes,$Digits).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' GB')
}
# v0.3.8: the LoRA folder is optional - create it at startup so the user has
# somewhere obvious to drop .safetensors files (never filled automatically).
function Ensure-SgLoraDir {
    $dir = Get-AbsoluteAppPath ([string]$script:Settings.LoraDir)
    if ([string]::IsNullOrWhiteSpace($dir)) { return '' }
    if (-not (Test-Path -LiteralPath $dir)) { try { [void][System.IO.Directory]::CreateDirectory($dir) } catch { return '' } }
    return $dir
}
# List LoRA stems usable in <lora:stem:strength> prompt tags: *.safetensors
# under the LoRA dir, stems must match [^:>]+ (the engine's tag regex would
# break otherwise). Returns stem|path pairs.
function Get-SgLoraFiles {
    $dir = Ensure-SgLoraDir
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return @() }
    try {
        return @(Get-ChildItem -LiteralPath $dir -Filter '*.safetensors' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.BaseName -match '^[^:>]+$' } |
            ForEach-Object { [pscustomobject]@{ Stem = $_.BaseName; Path = $_.FullName } })
    } catch { return @() }
}
# v0.3.46: the stems whose FILE is not a loadable safetensors - the LoRA
# tab marks them in a warning color and the run skips them, instead of the
# engine aborting the whole batch with 'cannot inspect LoRA'.
function Get-SgBrokenLoraStems {
    $bad=@()
    foreach($lfB in (Get-SgLoraFiles)){
        if(-not (Test-SgLoraFileValid ([string]$lfB.Path))){ $bad += [string]$lfB.Stem }
    }
    return $bad
}
# v0.3.46 (fix, live crash 2026-11-28): the LoRA tab tried to colour the
# BROKEN files by setting '.ForeColor' on the CheckedListBox ITEMS. A
# CheckedListBox item is a plain STRING - it has no ForeColor - so the line
# threw 'The property ForeColor cannot be found on this object' and the
# whole Generation-options dialog died before it could even open (live:
# logs\error-20261128_183031.935.txt). A CheckedListBox cannot owner-draw
# per-item colours, so the warning is carried by the item TEXT instead: a
# warning sign in front of the name, plus the red hint line underneath.
# Get-SgLoraStem strips the marker again wherever the item text is used as
# a stem (strengths, the <lora:name:strength> tag, the saved selection).
function Get-SgLoraItemText([string]$Stem,[string[]]$Broken) {
    if ($Broken -and ($Broken -contains $Stem)) { return ([string][char]0x26A0 + ' ' + $Stem) }
    return $Stem
}
function Get-SgLoraStem([string]$ItemText) {
    $t = [string]$ItemText
    if ($t.Length -gt 0 -and [int][char]$t[0] -eq 0x26A0) { $t = $t.Substring(1).TrimStart() }
    return $t
}
# v0.3.46: a .safetensors file that is NOT a real safetensors (a stub, a
# half-finished download, an HTML error page saved with the right extension)
# makes the ENGINE ABORT THE WHOLE RUN - 'unknown format' then 'cannot
# inspect LoRA' (live 2026-11-28: a 7-byte 'dummy' file in models\loras
# killed every generation that ticked it). The run path only checked that
# the file EXISTED, so one broken file in the folder was enough to break a
# batch. This reads the safetensors header (8-byte little-endian JSON
# length + the JSON itself) and reports whether the file can really load.
function Test-SgLoraFileValid {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $fi = Get-Item -LiteralPath $Path
        # 8 length bytes + at least '{x' + one byte of tensor data
        if ($fi.Length -lt 16) { return $false }
        $fs = [System.IO.File]::Open($Path,[System.IO.FileMode]::Open,[System.IO.FileAccess]::Read,[System.IO.FileShare]::ReadWrite)
        try {
            $lenBytes = New-Object byte[] 8
            if ($fs.Read($lenBytes,0,8) -ne 8) { return $false }
            $headerLen = [System.BitConverter]::ToUInt64($lenBytes,0)
            if ($headerLen -lt 2 -or $headerLen -gt 104857600) { return $false }
            if ((8 + $headerLen) -gt $fi.Length) { return $false }
            $first = New-Object byte[] 1
            $fs.Position = 8
            if ($fs.Read($first,0,1) -ne 1) { return $false }
            if ($first[0] -ne 123) { return $false }   # '{' - the JSON header must start
            # The tensor DATA must also be there: every entry in the header
            # carries data_offsets [begin,end], and the largest end has to fit
            # inside the file. A half-written download keeps a perfect JSON
            # header but is missing its bytes - that is what the engine
            # chokes on ('cannot inspect LoRA'), so it is caught here.
            $fs.Position = 8
            $jsonBytes = New-Object byte[] ([int]$headerLen)
            if ($fs.Read($jsonBytes,0,[int]$headerLen) -ne [int]$headerLen) { return $false }
            $header = [System.Text.Encoding]::UTF8.GetString($jsonBytes)
            $obj = $null
            try { $obj = $header | ConvertFrom-Json } catch { return $false }
            if ($null -eq $obj) { return $false }
            $maxEnd = [uint64]0
            foreach ($prop in $obj.PSObject.Properties) {
                if ($prop.Name -eq '__metadata__') { continue }
                $offsets = $null
                try { $offsets = $prop.Value.data_offsets } catch { $offsets = $null }
                if ($offsets -and $offsets.Count -ge 2) {
                    $end = [uint64]$offsets[1]
                    if ($end -gt $maxEnd) { $maxEnd = $end }
                }
            }
            if ((8 + $headerLen + $maxEnd) -gt $fi.Length) { return $false }
        } finally { $fs.Dispose() }
        return $true
    } catch { return $false }
}
# v0.3.10: catalog of OPTIONAL LoRA downloads published by Comfy-Org for
# Sootglass (repo Comfy-Org/MOSS-Image, folder loras/). The list is read from the
# Hugging Face API, so newly published LoRAs show up without a Sootglass update.
# Metadata only - no file is downloaded here.
function Get-SgLoraCatalog {
    # v0.3.53: on a network failure the function now returns the special
    # value 'CATALOG-UNREACHABLE' so the downloader dialog can say 'could
    # not reach the catalog' instead of silently presenting the built-in
    # offline list as if it were the live catalog.
    $repo='Comfy-Org/MOSS-Image'
    $items=@()
    try {
        $treeRaw=Invoke-RestMethod -Uri ('https://huggingface.co/api/models/'+$repo+'/tree/main?recursive=true') -Headers @{Accept='application/json';'User-Agent'='Sootglass-Studio'} -TimeoutSec 20
        $tree=@($treeRaw)
        # PS 5.1 can deliver the JSON array as one nested array object
        # (nondeterministic, seen live); unwrap it so matching works.
        if($tree.Count -ge 1 -and $tree[0] -isnot [pscustomobject] -and $tree[0] -is [System.Collections.IEnumerable]){
            $tree=@($tree[0] | ForEach-Object { $_ })
        }
        foreach($f in $tree){
            $p=[string]$f.path
            if($p -match '^loras/(.+\.safetensors)$'){
                # v0.3.52 (audit HIGH): the name comes from the REMOTE tree and
                # is later joined onto the local loras folder by the downloader
                # (Join-Path honours '..' and drive-root names) - a hostile or
                # malformed repo path could write OUTSIDE the loras folder.
                # Keep the leaf FILE name only and skip anything that reduces
                # to nothing.
                $name=[string][System.IO.Path]::GetFileName($Matches[1])
                if([string]::IsNullOrWhiteSpace($name) -or $name -eq '.' -or $name -eq '..'){ continue }
                $size=0
                if($f.lfs -and $f.lfs.size){ $size=[int64]$f.lfs.size } elseif($f.size){ $size=[int64]$f.size }
                # Hugging Face LFS oid is the file's SHA-256. Keep it in the
                # catalog so the LoRA downloader can reject same-sized
                # corruption before the file is moved into models\loras.
                $sha=''
                if($f.lfs -and [string]$f.lfs.oid -match '^[0-9a-fA-F]{64}$'){ $sha=([string]$f.lfs.oid).ToLowerInvariant() }
                $items += [pscustomobject]@{ Name=$name; Size=$size; Sha256=$sha; Url=('https://huggingface.co/'+$repo+'/resolve/main/'+$p) }
            }
        }
    } catch { return 'CATALOG-UNREACHABLE' }
    if(-not $items){
        # Offline fallback: the two LoRAs published for Sootglass (sizes in bytes).
        # v0.3.53: remember WHY so the dialog can say it - a network failure
        # used to look identical to 'the catalog has no LoRAs'.
        $items=@(
            [pscustomobject]@{ Name='moss_image_color_depth_control.safetensors'; Size=313063368; Sha256='e5c0c3efd05e4269207a39de6005798f14c90c6687c89c54eaffe4b76c43a763'; Url='https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/loras/moss_image_color_depth_control.safetensors' },
            [pscustomobject]@{ Name='moss_image_edit_lora_rank_64_bf16.safetensors'; Size=297382216; Sha256='17a48b8c605dcffdedb92a2b887d18cf316505be90802717669fb6556098dcdf'; Url='https://huggingface.co/Comfy-Org/MOSS-Image/resolve/main/loras/moss_image_edit_lora_rank_64_bf16.safetensors' }
        )
    }
    return $items
}
# v0.3.10: optional LoRA downloader window. Nothing is downloaded until the
# user ticks a LoRA and presses Download (the app never fetches them on its
# own). A downloaded file lands in models\loras and is immediately usable:
# the Generation dialog picks it up on its next refresh and the strength
# slider applies it as a <lora:name:strength> prompt tag.
# v0.3.45 (fix): buttons that rename themselves for the cancel state ('Close'
# -> 'Cancel' / 'Cancel install' -> 'Cancelling...') must not clip the new
# caption. Set the text and grow the button just enough to fit it, keeping
# the LEFT edge fixed (layout anchor); growth is clamped to the parent's
# client width and never shrinks below the design width.
function Set-SgButtonText([System.Windows.Forms.Button]$b,[string]$Text) {
    if($b.Text -ceq $Text){ return }
    $b.Text=$Text
    try {
        $sz=[System.Windows.Forms.TextRenderer]::MeasureText($Text,$b.Font)
        $need=[int]([math]::Ceiling($sz.Width))+14
        if($need -gt $b.Width){
            $maxW=$b.Width
            try { $maxW=([int]$b.Parent.ClientSize.Width)-$b.Left-6 } catch {}
            $b.Width=[Math]::Min($need,[Math]::Max($b.Width,$maxW))
        }
    } catch {}
}
function Show-SgLoraDownloadDialog([System.Windows.Forms.Form]$Owner=$null) {
    $loraDirAbs=Ensure-SgLoraDir
    if(-not $loraDirAbs){
        [System.Windows.Forms.MessageBox]::Show($Owner,'The LoRA folder could not be created. Check the Sootglass folder permissions.','LoRA models',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        return
    }
    $g=New-Object System.Windows.Forms.Form
    $g.Text='LoRA models (optional downloads)'; $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false
    # v0.3.13 DPI FIX: the fixed outer Size(620,392) did not account for the
    # 150% DPI window frame, so the bottom buttons ('Download selected',
    # 'Close') were half cut off, and the intro text (fixed 58 px height)
    # lost its last line mid-sentence. The content is now flowed from the
    # hint's real rendered height and the dialog is sized via ClientSize,
    # which is frame-independent - correct at any DPI.
    $g.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
    $hint=New-Object System.Windows.Forms.Label; $hint.Text='Optional LoRA add-ons published for Sootglass by Comfy-Org on Hugging Face. Nothing is downloaded until you tick a LoRA and press Download. Downloaded files are placed in:'+"`r`n"+$loraDirAbs+"`r`n"+'They become usable right away - check them in Generation... > LoRA and set a strength.'; $hint.Location=New-Object System.Drawing.Point(12,10); $hint.Size=New-Object System.Drawing.Size(584,96)
    # v0.3.46 (user): '?' manual button beside the intro text.
    $loraDlHelp=Add-Button $g '?' 608 8 26 24
    $loraDlHelp.Add_Click({ Show-SgManualExplainer $g 'LoRA - the short manual' (Get-SgLoraManualText $loraDirAbs) })
    try { $dlgTip2=New-Object System.Windows.Forms.ToolTip; $dlgTip2.AutoPopDelay=300000; $dlgTip2.InitialDelay=300; $dlgTip2.SetToolTip($loraDlHelp,'NEW TO LoRAs? Opens a short manual: what a LoRA is,'+"`r`n"+'how to use one, what Strength does.'); Add-SgTipDispose $dlgTip2 $g } catch {}; $hint.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($hint)
    $catalog=@(Get-SgLoraCatalog)
    $sgCatalogNote=$null
    if($catalog.Count -eq 1 -and [string]$catalog[0] -eq 'CATALOG-UNREACHABLE'){ $catalog=@(); $sgCatalogNote='could not reach the LoRA catalog - showing the built-in offline list' }
    # v0.3.13: real CheckBox per LoRA instead of a CheckedListBox - checking
    # an entry no longer paints the whole row with the selection highlight,
    # only the checkbox itself toggles. Entries are stacked in a themed panel.
    $loraPanel=New-Object System.Windows.Forms.Panel; $loraPanel.Location=New-Object System.Drawing.Point(12,($hint.Bottom+8)); $loraPanel.Size=New-Object System.Drawing.Size(584,196); $loraPanel.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $loraPanel.BorderStyle='FixedSingle'; $loraPanel.AutoScroll=$true; $g.Controls.Add($loraPanel)
    $loraChecks=New-Object System.Collections.ArrayList
    $installed=@{}
    foreach($lf in (Get-SgLoraFiles)){ $installed[[string]$lf.Stem]=$true }
    $entryInfo=@()
    foreach($cat in $catalog){
        $stem=[System.IO.Path]::GetFileNameWithoutExtension([string]$cat.Name)
        $isInstalled=($installed.ContainsKey($stem))
        $sizeText=if([int64]$cat.Size -gt 0){ [math]::Round(([int64]$cat.Size)/1MB,0).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' MB' } else { 'size unknown' }
        $state=if($isInstalled){ 'installed' } else { 'not installed' }
        $label=[string]$cat.Name+'  ('+$sizeText+', '+$state+')'
        $cb=New-Object System.Windows.Forms.CheckBox; $cb.Text=$label; $cb.AutoSize=$true; $cb.Location=New-Object System.Drawing.Point(8,(6+$loraChecks.Count*24)); $cb.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $loraPanel.Controls.Add($cb); [void]$loraChecks.Add($cb)
        $entryInfo += [pscustomobject]@{ Item=$cat; Stem=$stem; Installed=$isInstalled }
    }
    if($catalog.Count -eq 0){
        # v0.3.53: a network failure says so - 'no LoRAs published' is only
        # for a real empty catalog (the offline fallback list is shown in
        # both cases, but the reason differs).
        $cb0Text=if($sgCatalogNote){ '('+$sgCatalogNote+')' } else { '(no LoRAs published - check the internet connection)' }
        [void]$loraChecks.Add($null); $loraChecks[$loraChecks.Count-1]=New-Object System.Windows.Forms.Label; $cb0=$loraChecks[$loraChecks.Count-1]; $cb0.Text=$cb0Text; $cb0.AutoSize=$true; $cb0.Location=New-Object System.Drawing.Point(8,6); $cb0.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $loraPanel.Controls.Add($cb0)
    }
    $status=New-Object System.Windows.Forms.Label; $status.Text='Tick the LoRAs you want and press Download. Sootglass stays responsive while the file downloads.'; $status.Location=New-Object System.Drawing.Point(12,($loraPanel.Bottom+10)); $status.Size=New-Object System.Drawing.Size(584,36); $status.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($status)
    $progress=New-Object System.Windows.Forms.ProgressBar; $progress.Location=New-Object System.Drawing.Point(12,($status.Bottom+2)); $progress.Size=New-Object System.Drawing.Size(584,18); $progress.Style='Continuous'; $progress.Visible=$false; $g.Controls.Add($progress)
    $dlBtn=New-Object System.Windows.Forms.Button; $dlBtn.Text='Download selected'; $dlBtn.Location=New-Object System.Drawing.Point(344,($status.Bottom+46)); $dlBtn.Size=New-Object System.Drawing.Size(160,30); $dlBtn.FlatStyle='Flat'; $dlBtn.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $dlBtn.ForeColor=[System.Drawing.Color]::White; $g.Controls.Add($dlBtn)
    $closeBtn=New-Object System.Windows.Forms.Button; $closeBtn.Text='Close'; $closeBtn.Location=New-Object System.Drawing.Point(512,($status.Bottom+46)); $closeBtn.Size=New-Object System.Drawing.Size(96,30); $closeBtn.FlatStyle='Flat'; $closeBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $closeBtn.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Controls.Add($closeBtn)
    # v0.3.46 tooltip audit: download list + button.
    $ldTip=New-Object System.Windows.Forms.ToolTip; $ldTip.AutoPopDelay=300000; $ldTip.InitialDelay=300; Add-SgTipDispose $ldTip $g
    # v0.3.46 (live crash, 2026-11-28): this line still pointed at '$lb' - the
    # ListBox the download dialog USED to have. The list is a themed panel
    # of checkboxes now, so '$lb' was $null inside this function and
    # SetToolTip(null) threw an UNHANDLED UI exception every time the user
    # opened 'Get LoRAs...' (logs\error-20261128_120923.480.txt).
    $ldTip.SetToolTip($loraPanel,'Available files with size and download state (already downloaded files are marked).')
    $ldTip.SetToolTip($dlBtn,'Download the selected file(s) into the models folder.')
    $g.ClientSize=New-Object System.Drawing.Size(620,([Math]::Max(($dlBtn.Bottom+14),($closeBtn.Bottom+14))))
    $logDir=Join-Path $script:AppRoot 'logs'
    # v0.3.11 HOTFIX: the download used to run ON the UI thread, so a 300 MB
    # transfer froze the whole app ('not responding') until it finished.
    # The transfer now runs in a BACKGROUND RUNSPACE and the UI only polls a
    # shared state table on a timer - Sootglass stays fully responsive, shows the
    # byte progress and can be cancelled at any time.
    #
    # v0.3.11 CRITICAL (verified live on this machine): the shared state
    # lives in a SCRIPT-scoped hashtable, NOT in the click handler's local
    # variables. The timer tick fires later, from the message loop, long
    # after the click handler that started it has returned - and a plain
    # scriptblock does NOT see that handler's local variables ($state came
    # through as $null: the transfer would run in the background, but Sootglass
    # would never notice it finished, the .part file would never be moved
    # into models\loras and the progress bar would stay at 0%). The script
    # scope IS reachable from the tick handler, so everything shared lives
    # there. (GetNewClosure() would also capture the variables, but it runs
    # the handler in a module scope that cannot see the app's own functions
    # - the v0.1.19 crash - so the script scope is the safer choice.)
    $script:SgLoraDownload=@{}
    # The worker that runs in the background runspace. It only touches its
    # arguments and the shared hashtable, so it stays self-contained.
    $dlCode=@'
param($Url,$OutFile,$State)
$ErrorActionPreference='Stop'
try {
    [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
    $req=[System.Net.HttpWebRequest]::Create($Url)
    $req.Method='GET'; $req.Timeout=60000; $req.ReadWriteTimeout=120000; $req.UserAgent='Sootglass-Studio'
    $State['CurrentRequest']=$req
    if($State['CancelRequested']){ try { $req.Abort() } catch {}; throw 'Download cancelled by user.' }
    $resp=$req.GetResponse()
    $total=$resp.ContentLength
    if($total -gt 0){ $State['Total']=[long]$total }
    $State['StartUtc']=[datetime]::UtcNow
    $in=$resp.GetResponseStream(); $out=[System.IO.File]::Create($OutFile)
    try {
        $buf=New-Object byte[] 1048576
        while(($read=$in.Read($buf,0,$buf.Length)) -gt 0){
            if($State['CancelRequested']){ throw 'Download cancelled by user.' }
            $out.Write($buf,0,$read)
            $State['Bytes']=[long]$State['Bytes']+$read
        }
    } finally { $out.Close(); $in.Close(); $resp.Close(); $State['CurrentRequest']=$null }
    $State['Ok']=$true
} catch {
    if($State['CancelRequested']){ $State['Cancelled']=$true; $State['Done']=$true; return }
    $firstErr=$_.Exception.Message
    # Fallback: curl.exe gets through the old .NET HTTP stack when it fails.
    # v0.3.45: runs as a polled process so Cancel can kill it immediately.
    try {
        $curlExe=(Get-Command curl.exe -ErrorAction SilentlyContinue).Source
        if($curlExe){
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
            $psiC=New-Object System.Diagnostics.ProcessStartInfo
            $psiC.FileName=$curlExe; $psiC.UseShellExecute=$false; $psiC.CreateNoWindow=$true
            $psiC.Arguments='-sL --fail --show-error --max-time 7200 -o "'+$OutFile.Replace('"','\"')+'" "'+$Url.Replace('"','\"')+'"'
            $curlP=[System.Diagnostics.Process]::Start($psiC)
            $State['CurrentProcess']=$curlP
            $curlOk=$false
            while(-not $curlP.WaitForExit(250)){
                if($State['CancelRequested']){
                    try { $curlP.Kill() } catch {}
                    try { $curlP.WaitForExit(3000) } catch {}
                    try { $curlP.Dispose() } catch {}
                    $State['CurrentProcess']=$null
                    $State['Cancelled']=$true; $State['Done']=$true
                    return
                }
            }
            $curlExit=$curlP.ExitCode
            try { $curlP.Dispose() } catch {}
            $State['CurrentProcess']=$null
            # v0.3.45 (fix): a non-zero curl exit means a truncated/failed
            # transfer - a partial file with length > 0 is NOT success.
            if($curlExit -eq 0 -and (Test-Path -LiteralPath $OutFile)){
                $State['Bytes']=(Get-Item -LiteralPath $OutFile).Length
                $State['Ok']=$true
            } else { $State['Error']=$firstErr }
        } else { $State['Error']=$firstErr }
    } catch { $State['Error']=$firstErr }
}
$State['Done']=$true
'@
    $dlBtn.Add_Click({
        $picked=@()
        for($i=0;$i -lt $loraChecks.Count;$i++){ if($null -ne $loraChecks[$i] -and $loraChecks[$i].Checked -and $i -lt $entryInfo.Count){ $picked += $entryInfo[$i] } }
        if(-not $picked.Count){ $status.Text='Tick at least one LoRA first.'; return }
        # Only the files that are actually missing are transferred.
        $todo=@($picked | Where-Object { -not $_.Installed })
        if(-not $todo.Count){
            # v0.3.45 (fix): consistent with the engine reinstall guard - when
            # everything selected is already installed, offer a deliberate
            # re-download that overwrites, instead of a dead end. The file is
            # fetched to <name>.part and moved over with -Force, so the old
            # copy stays intact until the new one is complete.
            $reTotal=0
            foreach($ep in $picked){ $reTotal+=[int64]$ep.Item.Size }
            $reAnswer=[System.Windows.Forms.MessageBox]::Show($g,("Everything you selected is already installed.`r`n`r`nRe-download "+$picked.Count+" file(s), about "+[math]::Round($reTotal/1MB)+" MB, and overwrite the existing copies anyway?"),'LoRAs already installed',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
            if($reAnswer -ne [System.Windows.Forms.DialogResult]::Yes){
                $status.Text='Nothing to download - the selected LoRAs are already installed.'
                try { if(-not(Test-Path -LiteralPath $logDir)){ New-Item -ItemType Directory -Path $logDir -Force | Out-Null } } catch {}
                $stamp0=Get-Date -Format 'yyyyMMdd-HHmmss'
                try { @('LoRA download '+ (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) | Set-Content -LiteralPath (Join-Path $logDir ('lora-download-'+$stamp0+'.txt')) -Encoding UTF8 } catch {}
                return
            }
            $todo=@($picked)
        }
        $logLines=@('LoRA download '+ (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
        foreach($ep in $picked){
            $destPath=Join-Path $loraDirAbs ([string]$ep.Item.Name)
            if($ep.Installed -and (@($todo) -notcontains $ep)){ $logLines += ('SKIP '+$ep.Item.Name+': already installed at '+$destPath) }
            elseif($ep.Installed){ $logLines += ('QUEUED (overwrite) '+$ep.Item.Name+' -> '+$destPath) }
            else { $logLines += ('QUEUED '+$ep.Item.Name+' -> '+$destPath) }
        }
        try { if(-not(Test-Path -LiteralPath $logDir)){ New-Item -ItemType Directory -Path $logDir -Force | Out-Null } } catch {}
        $stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
        $dl=$script:SgLoraDownload
        $dl['Queue']=@($todo); $dl['Index']=0; $dl['Log']=$logLines
        $dl['LogFile']=(Join-Path $logDir ('lora-download-'+$stamp+'.txt'))
        $dl['Status']=$status; $dl['Progress']=$progress; $dl['Btn']=$dlBtn; $dl['Close']=$closeBtn; $dl['Form']=$g
        $dl['Dir']=$loraDirAbs; $dl['Code']=$dlCode; $dl['Active']=$true
        $dl['State']=$null; $dl['Runner']=$null; $dl['Job']=$null; $dl['Part']=''
        try { $dl['Log'] | Set-Content -LiteralPath $dl['LogFile'] -Encoding UTF8 } catch {}
        $dlBtn.Enabled=$false
        Set-SgButtonText $closeBtn 'Cancel'
        # Enter must not cancel a running transfer by accident.
        $g.AcceptButton=$null
        $progress.Visible=$true; $progress.Style='Continuous'; $progress.Value=0
        # --- start the FIRST transfer ---
        $cur=$dl['Queue'][0]
        $dest=Join-Path $dl['Dir'] ([string]$cur.Item.Name)
        $part=[string]$dest+'.part'
        $state=[System.Collections.Hashtable]::Synchronized((New-Object System.Collections.Hashtable))
        $state['Done']=$false; $state['Ok']=$false; $state['Error']=''; $state['Bytes']=0; $state['Total']=[int64]$cur.Item.Size; $state['StartUtc']=$null
        $dl['State']=$state; $dl['Dest']=$dest; $dl['Part']=$part; $dl['Name']=[string]$cur.Item.Name
        $runner=[powershell]::Create()
        [void]$runner.AddScript($dlCode).AddArgument([string]$cur.Item.Url).AddArgument($part).AddArgument($state)
        $dl['Runner']=$runner; $dl['Job']=$runner.BeginInvoke()
        $status.Text=('Downloading '+$dl['Name']+' ('+[math]::Round(([int64]$cur.Item.Size)/1MB,0).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' MB)...')
        $timer=New-Object System.Windows.Forms.Timer; $timer.Interval=250
        $dl['Timer']=$timer
        # The tick handler reads EVERYTHING it needs from the script-scoped
        # hashtable, so it never depends on the click handler's locals.
        $timer.Add_Tick({
            $dl=$script:SgLoraDownload
            if(-not $dl -or -not $dl['Active']){ return }
            $st=$dl['State']
            if($null -eq $st){ return }
            if(-not $st['Done']){
                # still transferring - update the progress read-out
                $b=[long]$st['Bytes']; $t=[long]$st['Total']
                $dl['Progress'].Maximum=100
                if($t -gt 0){ $dl['Progress'].Value=[Math]::Min(100,[int](($b*100)/$t)) }
                $etaT=''
                try {
                    if($st['StartUtc']){
                        $elL=([datetime]::UtcNow - [datetime]$st['StartUtc']).TotalSeconds
                        if($elL -gt 2 -and $b -gt 1MB){
                            $mbpsL=($b/1MB)/$elL
                            if($mbpsL -gt 0.01 -and $t -gt 0){ $etaT=' - about '+(Format-SgEta ((($t-$b)/1MB)/$mbpsL))+' left' }
                        }
                    }
                } catch {}
                $mb=[math]::Round($b/1MB,1).ToString([System.Globalization.CultureInfo]::InvariantCulture)
                if($t -gt 0){ $dl['Status'].Text=('Downloading '+$dl['Name']+': '+$mb+' MB of '+[math]::Round($t/1MB,0).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' MB ('+$dl['Progress'].Value+'%)'+$etaT) }
                else { $dl['Status'].Text=('Downloading '+$dl['Name']+': '+$mb+' MB'+$etaT) }
                return
            }
            # --- this file finished ---
            $dl['Timer'].Stop()
            try { [void]$dl['Runner'].EndInvoke($dl['Job']) } catch {}
            try { $dl['Runner'].Dispose() } catch {}
            $dl['Runner']=$null; $dl['Job']=$null
            if($st['Cancelled']){
                # v0.3.45: the worker was aborted cleanly - finish the cancel
                # here (timer was stopped above, runner is gone).
                $partNote=''
                try { if($dl['Part']){ Remove-Item -LiteralPath $dl['Part'] -Force -ErrorAction SilentlyContinue } } catch {}
                # v0.3.46 NIT fix: SilentlyContinue can still fail (locked file)
                # - only claim 'removed' when the file is actually gone.
                if($dl['Part'] -and (Test-Path -LiteralPath ([string]$dl['Part']) -PathType Leaf)){ $partNote=' (NOTE: the partial .part file could not be deleted and is still in the folder)' }
                $dl['Active']=$false
                # v0.3.53: the timer was only stopped here - one leaked
                # WinForms timer per cancelled download. Dispose it (a new
                # download creates a fresh timer anyway).
                try { $dl['Timer'].Stop(); $dl['Timer'].Dispose() } catch {} ; $dl['Timer']=$null
                $dl['Log']=@($dl['Log']) + ('CANCELLED '+$dl['Name']+': user cancelled; partial file removed from '+$dl['Dir']+$partNote)
                try { $dl['Log'] | Set-Content -LiteralPath $dl['LogFile'] -Encoding UTF8 } catch {}
                $dl['Progress'].Visible=$false
                $dl['Btn'].Enabled=$true
                Set-SgButtonText $dl['Close'] 'Close'; $dl['Close'].Enabled=$true
                $g.AcceptButton=$closeBtn
                $dl['Status'].Text='Download cancelled.'
                try { $dl['Log'] | Set-Content -LiteralPath $dl['LogFile'] -Encoding UTF8 } catch {}
                return
            }
            $item=$dl['Queue'][$dl['Index']]
            if($st['Ok']){
                try {
                    $got=(Get-Item -LiteralPath $dl['Part']).Length
                    if([int64]$item.Item.Size -gt 0 -and $got -ne [int64]$item.Item.Size){
                        throw ('size mismatch (got '+[math]::Round($got/1MB,0)+' MB, expected '+[math]::Round(([int64]$item.Item.Size)/1MB,0)+' MB)')
                    }
                    $expectedSha=[string]$item.Item.Sha256
                    if($expectedSha -notmatch '^[0-9a-fA-F]{64}$'){ throw 'The LoRA catalog did not provide a valid SHA-256 digest; the file was not installed.' }
                    if(-not (Test-SgFileSha256 ([string]$dl['Part']) $expectedSha)){ throw ('sha256 mismatch (expected '+$expectedSha+'); the file was not installed.') }
                    Move-Item -LiteralPath $dl['Part'] -Destination $dl['Dest'] -Force
                    $dl['Status'].Text=([string]$item.Stem+': downloaded ('+[math]::Round($got/1MB,0)+' MB). It is now usable in the LoRA list.')
                    $dl['Log']=@($dl['Log']) + ('OK '+$dl['Name']+' ('+[math]::Round($got/1MB,0)+' MB) -> '+$dl['Dest'])
                } catch {
                    $dl['Status'].Text=([string]$item.Stem+': download failed - '+$_.Exception.Message)
                    $dl['Log']=@($dl['Log']) + ('FAILED '+$dl['Name']+': '+$_.Exception.Message)
                    Remove-Item -LiteralPath $dl['Part'] -Force -ErrorAction SilentlyContinue
                }
            } else {
                $dl['Status'].Text=([string]$item.Stem+': download failed - '+[string]$st['Error'])
                $dl['Log']=@($dl['Log']) + ('FAILED '+$dl['Name']+': '+[string]$st['Error'])
                Remove-Item -LiteralPath $dl['Part'] -Force -ErrorAction SilentlyContinue
            }
            try { $dl['Log'] | Set-Content -LiteralPath $dl['LogFile'] -Encoding UTF8 } catch {}
            # --- next file, or all done ---
            $dl['Index']=[int]$dl['Index']+1
            if([int]$dl['Index'] -lt @($dl['Queue']).Count){
                $next=$dl['Queue'][[int]$dl['Index']]
                $dest2=Join-Path $dl['Dir'] ([string]$next.Item.Name)
                $part2=[string]$dest2+'.part'
                $state2=[System.Collections.Hashtable]::Synchronized((New-Object System.Collections.Hashtable))
                $state2['Done']=$false; $state2['Ok']=$false; $state2['Error']=''; $state2['Bytes']=0; $state2['Total']=[int64]$next.Item.Size
                $dl['State']=$state2; $dl['Dest']=$dest2; $dl['Part']=$part2; $dl['Name']=[string]$next.Item.Name
                $runner2=[powershell]::Create()
                [void]$runner2.AddScript($dl['Code']).AddArgument([string]$next.Item.Url).AddArgument($part2).AddArgument($state2)
                $dl['Runner']=$runner2; $dl['Job']=$runner2.BeginInvoke()
                $dl['Progress'].Value=0
                $dl['Status'].Text=('Downloading '+$dl['Name']+' ('+[math]::Round(([int64]$next.Item.Size)/1MB,0).ToString([System.Globalization.CultureInfo]::InvariantCulture)+' MB)...')
                $dl['Timer'].Start()
                return
            }
            # everything is done
            $dl['Active']=$false
            $dl['Timer'].Stop(); $dl['Timer'].Dispose()
            $dl['Progress'].Visible=$false
            $dl['Btn'].Enabled=$true
            Set-SgButtonText $dl['Close'] 'Close'
            $g.AcceptButton=$closeBtn
            $okCount=0; $failCount=0
            foreach($ln in @($dl['Log'])){ if([string]$ln -like 'OK *'){$okCount++} elseif([string]$ln -like 'FAILED *'){$failCount++} }
            $dl['Status'].Text=('Finished: '+$okCount+' downloaded, '+$failCount+' failed. The new LoRAs are ready in Generation options > LoRA.')
            try { $dl['Log'] | Set-Content -LiteralPath $dl['LogFile'] -Encoding UTF8 } catch {}
        })
        $timer.Start()
    })
    # Close / Cancel button. While a transfer runs it signals cancel to the
    # worker (abort request / kill curl) and lets the timer tick finish the
    # cleanup - Stop() on a runspace stuck in Stream.Read blocks the UI.
    $closeBtn.Add_Click({
        $dl=$script:SgLoraDownload
        if($dl -and $dl['Active']){
            $stC=$dl['State']
            if($stC){ $stC['CancelRequested']=$true }
            try { if($stC['CurrentRequest']){ $stC['CurrentRequest'].Abort() } } catch {}
            try { if($stC['CurrentProcess'] -and -not $stC['CurrentProcess'].HasExited){ $stC['CurrentProcess'].Kill() } } catch {}
            Set-SgButtonText $dl['Close'] 'Cancelling...'; $dl['Close'].Enabled=$false
            return
        }
        $g.Close()
    })
    # Closing the window (the X button) while a transfer runs signals cancel
    # the same way and keeps the window open until the tick cleans up.
    $g.Add_FormClosing({
        $dl=$script:SgLoraDownload
        if($dl -and $dl['Active']){
            $_.Cancel=$true
            $stC=$dl['State']
            if($stC){ $stC['CancelRequested']=$true }
            try { if($stC['CurrentRequest']){ $stC['CurrentRequest'].Abort() } } catch {}
            try { if($stC['CurrentProcess'] -and -not $stC['CurrentProcess'].HasExited){ $stC['CurrentProcess'].Kill() } } catch {}
            Set-SgButtonText $dl['Close'] 'Cancelling...'; $dl['Close'].Enabled=$false
        }
    })
    $g.AcceptButton=$closeBtn
    [void]$g.ShowDialog($Owner)
    $g.Dispose()
    # v0.3.53: the state table pinned the (now disposed) control tree for
    # the rest of the session. A new dialog open rebuilds it anyway.
    $script:SgLoraDownload=$null
}
function Get-RelativeAppPath([string]$value) {
    # Anchor relative paths to the app root FIRST: [IO.Path]::GetFullPath on a
    # bare relative path resolves against the PROCESS working directory (which
    # is NOT necessarily the app folder - a launcher or terminal can start
    # Sootglass from anywhere), so 'outputs' once became '<cwd>\outputs' and got
    # saved as a wrong absolute path (v0.1.46 bug, live-reproduced). Values
    # that are already absolute pass through Get-AbsoluteAppPath unchanged.
    try {
        $root = [System.IO.Path]::GetFullPath($script:AppRoot).TrimEnd('\') + '\'
        $full = [System.IO.Path]::GetFullPath((Get-AbsoluteAppPath $value))
        if ($full.StartsWith($root,[System.StringComparison]::OrdinalIgnoreCase)) { return $full.Substring($root.Length) }
        return $full
    } catch { return $value }
}
function ConvertTo-SgDouble([string]$text,[ref]$out) {
    # Locale-safe decimal parsing: accept both '0.6' and '0,6' regardless of
    # the Windows regional format (e.g. Danish uses comma and would otherwise
    # read '0.6' as the integer 6 because the dot is the thousands separator).
    $norm = ([string]$text).Trim().Replace(',','.')
    return [double]::TryParse($norm,[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,$out)
}

function ConvertFrom-SgDouble([double]$value) {
    # Locale-safe decimal formatting for engine arguments and stored settings:
    # always '0.6' style, never the regional '0,6' that the engine cannot read.
    return $value.ToString([System.Globalization.CultureInfo]::InvariantCulture)
}

# (the Quote-ProcessArgument definition moved to the very top of the file -
# the first-screen self-relaunch runs before this point and needs it defined)
function Test-SgImageDimension([int]$Dimension) {
    return ($Dimension -ge 64 -and $Dimension -le 8192 -and ($Dimension % 16 -eq 0))
}
function Get-SgScaledDimension([int]$Dimension,[double]$Scale) {
    return [int][Math]::Max(128,[Math]::Floor(($Dimension * $Scale) / 16.0) * 16)
}
function Test-SgLayoutPrompt([string]$Prompt) {
    if ([string]::IsNullOrWhiteSpace($Prompt) -or $Prompt.TrimStart().Substring(0,1) -ne '{') { return $false }
    try {
        $layout=ConvertFrom-Json -InputObject $Prompt -ErrorAction Stop
        return ($layout -is [pscustomobject] -and
            $null -ne $layout.PSObject.Properties['summary'] -and
            $null -ne $layout.PSObject.Properties['items'] -and
            $null -ne $layout.PSObject.Properties['bbox_coord_space'] -and
            $null -ne $layout.PSObject.Properties['bbox_format'])
    } catch {
        return $false
    }
}
function Get-SgEngineCommit([string]$enginePath) {
    # Reads the installed engine version: sd-cli.exe prints e.g.
    # 'stable-diffusion.cpp version unknown, commit c6dfa9d'. Returns the
    # commit hash in lower case, or '' when it cannot be determined.
    if ([string]::IsNullOrWhiteSpace($enginePath) -or -not (Test-Path -LiteralPath $enginePath -PathType Leaf)) { return '' }
    try {
        $out = Get-SgEngineVersionOutput $enginePath
        if ($out -match 'commit\s+([0-9a-fA-F]{6,40})') { return $Matches[1].ToLowerInvariant() }
    } catch {}
    return ''
}
function Get-SgEngineVersionOutput([string]$enginePath) {
    # Runs the engine once and returns its version output (stdout+stderr).
    # Empty result means the executable did not produce any output (missing
    # DLLs, broken exe, antivirus blocking) - used to verify the engine
    # actually starts after an update and again after a failure-restore.
    # v0.3.45: runs as a polled process with a timeout instead of '2>&1' -
    # under $ErrorActionPreference='Stop', ANY native stderr line turns that
    # redirect into a terminating error, which made a perfectly good engine
    # report as 'does not start' and triggered a rollback.
    if ([string]::IsNullOrWhiteSpace($enginePath) -or -not (Test-Path -LiteralPath $enginePath -PathType Leaf)) { return '' }
    try {
        $psiV=New-Object System.Diagnostics.ProcessStartInfo
        $psiV.FileName=$enginePath; $psiV.Arguments='--version'; $psiV.UseShellExecute=$false
        $psiV.CreateNoWindow=$true; $psiV.RedirectStandardOutput=$true; $psiV.RedirectStandardError=$true
        $pV=[System.Diagnostics.Process]::Start($psiV)
        $outV=$pV.StandardOutput.ReadToEndAsync(); $errV=$pV.StandardError.ReadToEndAsync()
        if(-not $pV.WaitForExit(15000)){ try { $pV.Kill() } catch {}; try { $pV.WaitForExit(3000) } catch {} }
        # v0.3.52 (audit HIGH): a Kill() (or a grandchild that inherited the
        # pipe handles) can leave the ReadToEndAsync tasks UNFINISHED forever -
        # reading .Result on them blocked the UI thread indefinitely. The
        # reads are now bounded with Task.Wait(3s); a task that is not done
        # simply contributes nothing (the result is 'no output -> verify
        # failed', which already has a well-defined recovery path).
        $outT=''; $errT=''
        try { if($outV.Wait(3000)){ $outT=[string]$outV.Result } } catch {}
        try { if($errV.Wait(3000)){ $errT=[string]$errV.Result } } catch {}
        $outV2=($outT+' '+$errT).Trim()
        try { $pV.Dispose() } catch {}
        if ([string]::IsNullOrWhiteSpace($outV2)) { return '' }
        return $outV2
    } catch { return '' }
}
function Test-SgZipDigest([string]$zipPath,$asset,[switch]$RequireDigest) {
    # GitHub publishes a sha256 digest for release assets when available; a
    # mismatch means the download is corrupt and must not be installed.
    $digest=[string]$asset.digest
    if([string]::IsNullOrWhiteSpace($digest)){
        if($RequireDigest){ throw 'GitHub did not provide a SHA-256 digest for this Sootglass release. The update was not installed.' }
        return
    }
    if($digest -notmatch '^sha256:([0-9a-fA-F]{64})$'){ throw 'GitHub provided an invalid SHA-256 digest for this release. The update was not installed.' }
    $expected=$Matches[1].ToLowerInvariant()
    $hash=(Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if($hash -ne $expected){ throw ('The downloaded file is corrupt (sha256 mismatch: expected '+$expected+', got '+$hash+').') }
}
function Get-SgEngineCacheInfo([string]$engineBin) {
    # v0.3.3: per-commit cache of the installed engine files, stored as ONE
    # compressed zip: engines\cache-<commit>.zip (with a manifest.txt entry).
    # If exactly one (or a few) engine files are lost later, ONLY those entries
    # are extracted from the zip back into bin - no 437 MB release download.
    # Returns $null or @{ ZipPath; Commit; Missing=@(names missing in bin) }.
    if([string]::IsNullOrWhiteSpace($engineBin)){ return $null }
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $root=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines'
    $zips=@(Get-ChildItem -LiteralPath $root -File -Filter 'cache-*.zip' -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
    foreach($z in $zips){
        try {
            $archive=[System.IO.Compression.ZipFile]::OpenRead($z.FullName)
            try {
                $mf=@($archive.Entries | Where-Object { [string]$_.FullName -eq 'manifest.txt' } | Select-Object -First 1)
                if($mf){
                    $sr=New-Object System.IO.StreamReader($mf.Open())
                    try { $lines=@($sr.ReadToEnd() -split "`r?`n" | Where-Object { $_.Trim() }) } finally { $sr.Dispose() }
                    $missing=@()
                    foreach($line in $lines){
                        $n=($line -split "`t")[0]
                        if($n -like '*`t*'){ $n=($n -split '`t')[0] }
                        if($n -and -not (Test-Path -LiteralPath (Join-Path $engineBin $n) -PathType Leaf)){
                            # only count files the zip actually contains
                            if(@($archive.Entries | Where-Object { [System.IO.Path]::GetFileName([string]$_.FullName) -eq $n }).Count -gt 0){ $missing+=$n }
                        }
                    }
                    if($missing.Count -gt 0){ return @{ ZipPath=$z.FullName; Commit=($z.BaseName -replace '^cache-',''); Missing=$missing } }
                }
            } finally { $archive.Dispose() }
        } catch { }
    }
    return $null
}

# v0.3.46: map a commit to the release tag it was published under
# (master-1148-58d1126). The updater shows that ONE name for a build
# everywhere - the installed engine, the release list and the rollback
# targets must not use different names for the same thing.
function Get-SgEngineTagMap() {
    if($script:SgEngineTagMapDone){ return $script:SgEngineTagMap }
    $script:SgEngineTagMapDone=$true
    $map=@{}
    try {
        [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
        # The rolling releases are NOT git tags - they are release titles
        # (master-1148-58d1126). The release list is the only place that
        # knows them, so the last 100 releases are read once.
        $uri='https://api.github.com/repos/leejet/stable-diffusion.cpp/releases?per_page=100'
        $rels=Invoke-RestMethod -Uri $uri -Method Get -Headers @{Accept='application/vnd.github+json';'User-Agent'='Sootglass-Studio'} -TimeoutSec 20
        foreach($r in @($rels)){
            $nm=[string]$r.tag_name
            $sh=Get-SgEngineCommitFromTag $nm
            if($nm -and $sh){ $map[$sh.ToLowerInvariant()]=$nm }
        }
    } catch { }
    $script:SgEngineTagMap=$map
    return $map
}
function Get-SgEngineTagForCommit([string]$Sha,[hashtable]$Map) {
    $s=([string]$Sha).Trim().ToLowerInvariant()
    if(-not $s){ return '' }
    if($Map -and $Map.ContainsKey($s)){ return [string]$Map[$s] }
    if($s.Length -gt 7){
        $s7=$s.Substring(0,7)
        if($Map -and $Map.ContainsKey($s7)){ return [string]$Map[$s7] }
    }
    return ''
}

# v0.3.46: the tag of the build that is installed RIGHT NOW. It is written
# by every successful update (engines\installed-build.txt), so the panel
# can name the installed build even when it is too old for GitHub's
# release list - and without asking the network every time.
function Get-SgInstalledBuildTag([string]$engineBin,[string]$Commit) {
    if([string]::IsNullOrWhiteSpace($Commit)){ return '' }
    try {
        $f=Join-Path (Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines') 'installed-build.txt'
        if(Test-Path -LiteralPath $f -PathType Leaf){
            foreach($ln in @([string](Get-Content -LiteralPath $f -Raw) -split "`r?`n")){
                if($ln -match '^tag=(.+)$'){
                    $t=$Matches[1].Trim()
                    if($t -and (Get-SgEngineCommitFromTag $t) -eq $Commit){ return $t }
                }
            }
        }
    } catch { }
    return ''
}

# v0.3.46: every engine update keeps the installed engine files as ONE zip
# (engines\cache-<commit>.zip). Such a local copy can install its own
# commit again - or an OLDER one (a rollback to a previous engine build) -
# with no download at all. The updater marks the releases that are
# available offline this way.
function Get-SgLocalEngineCaches([string]$engineBin) {
    $res=@{}
    if([string]::IsNullOrWhiteSpace($engineBin)){ return $res }
    try { Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem } catch { return $res }
    $root=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines'
    $zips=@(Get-ChildItem -LiteralPath $root -File -Filter 'cache-*.zip' -ErrorAction SilentlyContinue)
    foreach($z in $zips){
        $commit=([string]$z.BaseName -replace '^cache-','').Trim().ToLowerInvariant()
        if(-not $commit){ continue }
        try {
            $archive=[System.IO.Compression.ZipFile]::OpenRead($z.FullName)
            try {
                $names=@()
                $meta=@{}
                foreach($e in $archive.Entries){
                    if([string]::IsNullOrWhiteSpace($e.Name)){ continue }
                    if([string]$e.FullName -eq 'manifest.txt'){ continue }
                    if([string]$e.FullName -eq 'meta.txt'){
                        try {
                            $srM=New-Object System.IO.StreamReader($e.Open())
                            try { $txtM=$srM.ReadToEnd() } finally { $srM.Dispose() }
                            foreach($lnM in @($txtM -split "`r?`n")){
                                if($lnM -match '^([^=]+)=(.*)$'){ $meta[$Matches[1].Trim()]=$Matches[2].Trim() }
                            }
                        } catch { }
                        continue
                    }
                    $names+=[string]$e.Name
                }
                if($names.Count -gt 0){
                    $savedOn=[string]$meta['saved']
                    if(-not $savedOn){ try { $savedOn=$z.LastWriteTime.ToString('yyyy-MM-dd') } catch { $savedOn='' } }
                    $res[$commit]=@{ ZipPath=[string]$z.FullName; Files=$names; Tag=[string]$meta['tag']; SavedOn=$savedOn }
                }
            } finally { $archive.Dispose() }
        } catch { }
    }
    return $res
}

# v0.3.46: which engine family a set of files belongs to (cuda / vulkan /
# cpu). A local engine copy may only be installed over the same kind of
# engine it was made from - a CUDA build must not replace a Vulkan one.
function Get-SgEngineFamilyOfFiles([string[]]$Names) {
    if($null -eq $Names -or $Names.Count -eq 0){ return '?' }
    if(@($Names | Where-Object { $_ -eq 'ggml-cuda.dll' }).Count -gt 0){ return 'cuda' }
    if(@($Names | Where-Object { $_ -eq 'ggml-vulkan.dll' }).Count -gt 0){ return 'vulkan' }
    if(@($Names | Where-Object { $_ -eq 'sd-cli.exe' }).Count -gt 0){ return 'cpu' }
    return '?'
}
function Get-SgEngineFamilyOfKey([string]$Key) {
    $k=([string]$Key).ToLowerInvariant()
    if($k -like 'cuda*'){ return 'cuda' }
    if($k -eq 'vulkan'){ return 'vulkan' }
    if($k -eq 'cpu'){ return 'cpu' }
    return '?'
}

# v0.3.46: are two files byte-identical? The engine backup only stores the
# files that really change - a file that is identical to the new one needs
# no backup (a rollback can simply keep the copy already in bin).
function Test-SgFilesIdentical([string]$A,[string]$B) {
    try {
        if(-not (Test-Path -LiteralPath $A -PathType Leaf)){ return $false }
        if(-not (Test-Path -LiteralPath $B -PathType Leaf)){ return $false }
        $fa=Get-Item -LiteralPath $A; $fb=Get-Item -LiteralPath $B
        if($fa.Length -ne $fb.Length){ return $false }
        $ha=(Get-FileHash -LiteralPath $A -Algorithm SHA256).Hash
        $hb=(Get-FileHash -LiteralPath $B -Algorithm SHA256).Hash
        return ($ha -eq $hb)
    } catch { return $false }
}

# v0.3.46: LAYOUT EDITOR - compose a background and one subject layer at
# exact pixel coordinates into a single PNG that is used as an img2img init
# image ('--init-img' + '--strength'). The engine repaints the composite
# into a finished image, so the layout guides composition while the model
# supplies the detail (A-mode: engine repaints everything from the layout).
# v0.3.46 fix (2026-11-27): layouts dir used to grow unbounded and 1-second
# stamps could collide when two layouts were armed within the same second.
# Layouts are now stamped to the millisecond and pruned: the newest 20
# layouts (with their masks) are kept, older sets are deleted. Pruning is
# best-effort - a locked file just survives to the next save.
function Prune-SgLayoutFiles([int]$Keep=20) {
    try {
        $dir=Join-Path $script:AppRoot 'layouts'
        if(-not (Test-Path -LiteralPath $dir)){ return }
        $groups=@{}
        Get-ChildItem -LiteralPath $dir -Filter 'layout-*.png' -File -ErrorAction SilentlyContinue | ForEach-Object {
            if($_.Name -match '^layout-(?<stamp>.+?)(?<ext>\.mask2\.png|\.mask\.png|\.png)$'){
                $stamp=$Matches['stamp']
                if(-not $groups.ContainsKey($stamp)){ $groups[$stamp]=@() }
                $groups[$stamp]+=$_.FullName
            }
        }
        $i=0
        foreach($stamp in ($groups.Keys | Sort-Object -Descending)){
            $i++
            if($i -gt $Keep){ $groups[$stamp] | ForEach-Object { Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue } }
        }
    } catch { try { [void](Write-SgErrorLog 'Layout prune failed' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
}
function Show-SgManualExplainer([System.Windows.Forms.Form]$Owner,[string]$Title,[string]$Body) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $m=New-Object System.Windows.Forms.Form
    $m.Text=$Title; $m.ClientSize=New-Object System.Drawing.Size(720,560); $m.StartPosition='CenterParent'
    # v0.3.46 (user: 'make sure users can drag the manual where they want,
    # so they can try something step by step in sg, and keep the manual
    # handy'): the manual opens NON-MODAL ($m.Show, not ShowDialog - you
    # can click back into Sootglass and try each step while reading), it
    # stays ALWAYS ON TOP so it never gets buried, and it is RESIZABLE
    # (drag the title bar to move it, drag an edge to size it, minimize to
    # park it in the taskbar).
    $m.FormBorderStyle='Sizable'; $m.MinimizeBox=$true; $m.MaximizeBox=$true; $m.TopMost=$true
    $m.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $m.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245)
    $m.Font=New-Object System.Drawing.Font('Segoe UI',10)
    $tb=New-Object System.Windows.Forms.TextBox; $tb.Multiline=$true; $tb.ReadOnly=$true; $tb.ScrollBars='Vertical'; $tb.WordWrap=$true
    $tb.Text=$Body; $tb.Location=New-Object System.Drawing.Point(12,12); $tb.Size=New-Object System.Drawing.Size(696,492)
    $tb.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $tb.ForeColor=[System.Drawing.Color]::FromArgb(214,222,235); $tb.BorderStyle='FixedSingle'
    try { $tb.TabStop=$false } catch {}
    $m.Controls.Add($tb)
    $cb=New-Object System.Windows.Forms.Button; $cb.Text='Close'; $cb.Location=New-Object System.Drawing.Point(608,512); $cb.Size=New-Object System.Drawing.Size(100,30)
    $cb.FlatStyle='Flat'; $cb.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $cb.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245)
    # v0.3.46 fix: the manual went NON-MODAL ($m.Show and return) - the click
    # handler then fires AFTER this function has returned, when the function
    # local $m no longer resolves, so '$m.Close()' did NOTHING (bug: the Close
    # button appeared dead). $this = the button that raised the event; its
    # form is the manual itself. Also wire the title-bar X (that one worked
    # before because it is handled by the form itself, not a PS handler).
    $cb.Add_Click({ $this.FindForm().Close() })
    $m.Controls.Add($cb)
    $m.Show($Owner)
}
function Get-SgLoraManualText([string]$loraDir) {
return @"
WHAT IS A LoRA?

A LoRA (Low-Rank Adaptation) is a SMALL add-on file that teaches the model ONE specific thing it does not render well by itself - a particular face or character, a clothing style, an art style, a pose. The base model is never changed; the LoRA is mixed in only while it is ticked, like an ingredient added to the pot that you can take back out.

HOW DO I USE ONE?

1. Get a LoRA file (.safetensors): use 'Get LoRAs...' (the two official add-ons for Sootglass), or copy a MOSS-Image LoRA you downloaded elsewhere into the LoRA folder. SDXL LoRAs are not compatible with this model.
2. Open 'Settings...' (left column) > LoRA tab.
3. TICK the LoRA in the list - from now on it is mixed into EVERY image you render until you untick it.
4. Select it in the list and set its Strength on the right.

STRENGTH - THE MIXING DIAL

  1.0     full effect (start here)
  0.7-0.8 subtle, blends gently with your prompt
  < 0.5   barely there
  > 1.2   exaggerated - can distort faces and hands

The strength is saved PER LoRA - each one remembers its own dial.

HOW LoRA AND PROMPT WORK TOGETHER

The LoRA supplies a LOOK or a THING; your prompt still decides what the picture shows. Think: 'LoRA = how it looks, prompt = what it shows'. A style LoRA makes the image painterly IF your prompt asks for something to paint. A character LoRA appears when you mention it - many LoRAs use a trigger word (see the LoRA's download page).
If nothing changes, raise the strength. If the whole image warps, lower it. If the wrong thing changes, write the prompt more precisely.

THE FILES

- LoRA folder: $loraDir
- 'Rescan folder' re-reads it and keeps your saved strengths.
- 'Open folder' shows it in Explorer.
- Untick everything to go back to the plain model - nothing was ever permanently modified.
"@
}
function Get-SgLayoutManualText {
return @'
WHAT IS LAYOUT FOR?

Your prompt tells the engine WHAT to render - but the engine decides WHERE everything sits in the frame. Layout fixes that: you compose the picture yourself first, and the engine paints its finished version of YOUR composition.

THE FLOW

1. Click 'Layout: none' - the layout editor opens.
2. Pick a canvas size (top right). This becomes your output resolution.
3. BACKGROUND: load a photo, or fill with a solid color.
4. SUBJECT: import a picture (a transparent PNG works best) and drag it exactly where it should stand. The X / Y / W / H boxes are that position in pixels; the mouse wheel zooms.
5. Press 'Use as init image'. The composite is saved and becomes the engine's starting image.
6. On the main window the button now reads 'Layout: ...' - Generate paints the finished image FROM your composition.

REFERENCE EDIT - CHANGE A PICTURE, KEEP THE PERSON

'Use as init image' REPAINTS your composition; 'Use as reference' keeps it as the thing being edited. Use the reference path for 'keep her face, change the jacket' or 'same character, new scene': the face, identity and framing survive, and your prompt describes only the change. No strength or mask is involved. A full-size reference keeps identity best but is slower; a 512 px copy is a faster draft (the composition may drift more).

WHAT THE ENGINE DOES WITH IT (img2img)

The engine starts from your composite and progressively re-renders it toward your prompt. The STRENGTH box decides how far it may drift: low strength stays close to your layout; high strength gives the engine freedom - and the freedom to move things.

THE THREE 'WHAT SHOULD THE ENGINE REPAINT?' MODES

- Everything: the engine re-imagines the WHOLE scene from your prompt. The layout is a sketch; nothing survives pixel-exact.
- Only the subject: the subject AREA is repainted; the background stays pixel-exact.
- Only the scene around the subject: the background is repainted; your subject photo survives pixel-exact.

PAINT MASK - THE FINE-GRAINED VERSION

In the editor, check 'Paint mask' to mark EXACTLY what the prompt may change:
- Drag to brush an area. 'Fill' masks a whole similar-color region in one click - the fast way to cover hair.
- 'Erase' + 'Fill' checked together = flood-erase: click a leaked blob and the WHOLE blob drops out of the mask.
- 'Grow' / 'Shrink' tidy the mask edge; 'Undo' steps back.
- 'Use as init image' arms it: at render time the engine repaints ONLY the white area, and everything outside is restored pixel-exact from your layout afterwards (feathered at the edge so no seam shows).

KEEP-FACE RESTORE (Options menu)

Choose how strictly the untouched region is protected when the image finishes:
- Full: pixel-exact face, feathered edge.
- Soft: 85% original + a touch of engine grain/lighting (less 'pasted-on').
- Off: the engine output is kept untouched - nothing changes at the end.

THE SMALL 'x' BESIDE LAYOUT

It discards the composed layout: Generate then goes back to pure text-to-image with no init image at all.
'@
}
function Show-SgLayoutEditor([System.Windows.Forms.Form]$Owner,[System.Windows.Forms.ListBox]$SourceList) {# v0.3.46 (user: 'maybe add a question mark, that pops up a manual style
# explainer?'): the Layout and LoRA machinery had grown too clever for a
# noob - '?' buttons now open a proper manual-style window that explains
# the whole thing in plain words, including everything we learned the
# hard way (init image, strength, repaint modes, paint mask, flood
# erase, keep-face restore, LoRA strength dial).

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $cBg=[System.Drawing.Color]::FromArgb(13,17,25); $cPanel=[System.Drawing.Color]::FromArgb(16,21,30)
    $cText=[System.Drawing.Color]::FromArgb(214,222,235); $cMuted=[System.Drawing.Color]::FromArgb(110,124,148)
    $cBorder=[System.Drawing.Color]::FromArgb(39,51,69)
    $g=New-Object System.Windows.Forms.Form
    $g.Text='Layout editor - compose the init image'
    $g.BackColor=$cBg; $g.ForeColor=$cText
    $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false
    $g.Size=New-Object System.Drawing.Size(920,660)
    $cvs=New-Object System.Windows.Forms.PictureBox
    # v0.3.46 (user: 'every added button makes less space for preview'): the
    # toolbar/status rows sat at the old compact layout leaving ~110px idle
    # below them; the canvas now uses the reclaimed height (430 -> 540).
    $cvs.Location=New-Object System.Drawing.Point(12,12); $cvs.Size=New-Object System.Drawing.Size(560,540)
    $cvs.BackColor=$cPanel; $cvs.SizeMode='Zoom'; $cvs.BorderStyle='FixedSingle'
    $g.Controls.Add($cvs)
    # --- state -----------------------------------------------------------
    # Qwen audit finding 3: the canvas must match the run resolution the
    # user sees RIGHT NOW (the Width/Height boxes), not the last SAVED
    # Settings value (which is only written on Generate) - otherwise the
    # armed init+mask are stretched to a different aspect on Generate and
    # the 'pixel-exact keep' silently misses the subject.
    $editorW=0; $editorH=0
    try { $editorW=[int]$wBox.Text; $editorH=[int]$hBox.Text } catch {}
    if($editorW -lt 64 -or $editorW -gt 8192){ $editorW=[int]$script:Settings.Width }
    if($editorH -lt 64 -or $editorH -gt 8192){ $editorH=[int]$script:Settings.Height }
    $L=@{
        W=$editorW; H=$editorH
        BgImage=$null; BgColor=[System.Drawing.Color]::FromArgb(24,29,40)
        Subject=$null; SX=0; SY=0; SW=0; SH=0
        PreviewScale=1.0; DragOff=[System.Drawing.Point]::Empty
        # v0.3.46 PAINTED MASK: white strokes on a black bitmap = the exact
        # repaint region. PaintMode/Erase are the toolbar state; Painting/
        # LastPt track the active stroke; HasPaint is recomputed from the
        # bitmap at commit (erasing can wipe every stroke).
        # v0.3.46 PAINTED MASK: white strokes on a black bitmap = the exact
        # repaint region. PaintMode/Erase/Fill are the toolbar state;
        # Painting/LastPt track the active stroke; HasPaint is recomputed
        # from the bitmap at commit (erasing can wipe every stroke).
        PaintMode=$false; Erase=$false; Fill=$false; PaintBmp=$null; HasPaint=$false; Painting=$false; LastPt=$null
        Undo=(New-Object System.Collections.ArrayList)
        # v0.3.46 zoom: wheel over the canvas zooms in/out AT THE CURSOR -
        # the canvas point under the mouse stays anchored while zooming.
        # ZoomCx/Cy = the view center in CANVAS coordinates.
        Zoom=1.0; ZoomCx=$editorW/2.0; ZoomCy=$editorH/2.0
    }
    # v0.3.46 paint v2: the composite (background + subject) is built by ONE
    # helper - the preview, the fill tool's source and the commit all need
    # the exact same pixels.
    function New-SgCompositeBmp {
        $bmp=New-Object System.Drawing.Bitmap $L.W,$L.H
        $gr=[System.Drawing.Graphics]::FromImage($bmp)
        try {
            $gr.Clear($L.BgColor)
            if($L.BgImage){ $gr.InterpolationMode='HighQualityBicubic'; $gr.DrawImage($L.BgImage,0,0,$L.W,$L.H) }
            if($L.Subject){ $gr.InterpolationMode='HighQualityBicubic'; $gr.DrawImage($L.Subject,$L.SX,$L.SY,$L.SW,$L.SH) }
        } finally { $gr.Dispose() }
        return $bmp
    }
    function Update-SgPreview {
        $bmp=New-SgCompositeBmp
        $gr=[System.Drawing.Graphics]::FromImage($bmp)
        try {
            # v0.3.46 paint: translucent red tint where the painted mask is,
            # so the user sees exactly which pixels the engine will repaint.
            # ColorMatrix maps white -> (red, alpha 0.55) and black -> fully
            # transparent; drawn UNDER the grip so the grip stays visible.
            try {
                if($L.PaintBmp -and ($L.PaintMode -or $L.HasPaint)){
                    $cmT=New-Object System.Drawing.Imaging.ColorMatrix
                    $cmT.Matrix11=1.0; $cmT.Matrix22=0.25; $cmT.Matrix33=0.25; $cmT.Matrix41=0.55
                    $iaT=New-Object System.Drawing.Imaging.ImageAttributes
                    $iaT.SetColorMatrix($cmT)
                    $rectT=New-Object System.Drawing.Rectangle -ArgumentList 0,0,$L.W,$L.H
                    $gr.DrawImage($L.PaintBmp,$rectT,0,0,$L.W,$L.H,[System.Drawing.GraphicsUnit]::Pixel,$iaT)
                    $iaT.Dispose()
                }
            } catch {}
            if($L.Subject){
                # v0.3.46 (discoverability): draw a visible resize grip at the
                # subject's SE corner - users could not find the invisible
                # drag zone ('still cant drag anything'). Also used by the
                # hover cursor logic via the same geometry.
                # NOTE (live bug): New-Object Type($a+$b,$c+$d) is MISPARSED in
                # argument mode (the whole 'Type(...)' became a string arg and
                # the + resolved against an Object[] - '[Object[]] does not
                # contain op_Addition' in the load handler). Use explicit
                # -ArgumentList with precomputed ints.
                $gripPx=[int][Math]::Max(6,[Math]::Round(14/[Math]::Max(0.01,$script:SgCanvasScale)))
                $gripAx=[int]($L.SX+$L.SW); $gripAy=[int]($L.SY+$L.SH)
                $gripBx=[int]($L.SX+$L.SW-$gripPx); $gripBy=[int]($L.SY+$L.SH)
                $gripCx=[int]($L.SX+$L.SW); $gripCy=[int]($L.SY+$L.SH-$gripPx)
                $p1=New-Object System.Drawing.Point -ArgumentList $gripAx,$gripAy
                $p2=New-Object System.Drawing.Point -ArgumentList $gripBx,$gripBy
                $p3=New-Object System.Drawing.Point -ArgumentList $gripCx,$gripCy
                $pts=@($p1,$p2,$p3)
                $gripBrush=New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220,86,156,214))
                try { $gr.FillPolygon($gripBrush,$pts) } finally { $gripBrush.Dispose() }
            }
            # v0.3.46 (user request): the 'no subject yet' guidance is drawn
            # INSIDE the canvas (wrapped, muted) instead of the status line -
            # it used to wrap and half-clip there ('text nearly hidden').
            # Font scales with the preview so it stays readable at any size.
            if(-not $L.Subject -and -not $L.BgImage){
                try {
                    $scaleL=[Math]::Min([double]$cvs.ClientSize.Width/[double]$L.W,[double]$cvs.ClientSize.Height/[double]$L.H)
                    $fontPx=[double][Math]::Max(12,[Math]::Round(13/[Math]::Max(0.05,$scaleL)))
                    $hintFont=New-Object System.Drawing.Font -ArgumentList 'Segoe UI',[float]$fontPx
                    $hintBrush=New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150,110,124,148))
                    try {
                        $sfH=New-Object System.Drawing.StringFormat
                        $sfH.Alignment=[System.Drawing.StringAlignment]::Center; $sfH.LineAlignment=[System.Drawing.StringAlignment]::Center
                        $textR=New-Object System.Drawing.RectangleF -ArgumentList ([float]($L.W*0.08)),([float]($L.H*0.35)),([float]($L.W*0.84)),([float]($L.H*0.3))
                        $gr.DrawString("no subject yet - pick a picture in the Generated images list, then click 'Use selected picture'",$hintFont,$hintBrush,$textR,$sfH)
                    } finally { $sfH.Dispose(); $hintFont.Dispose(); $hintBrush.Dispose() }
                } catch {}
            }
        } finally { $gr.Dispose() }
        # v0.3.46 zoom: when zoomed in, show the CROPPED view region instead
        # of the whole canvas (Zoom letterboxes the crop the same way); the
        # crop is copied 1:1 so the Zoom scale-up stays smooth.
        $old=$cvs.Image
        $vrZ=Get-SgViewRect
        if($vrZ[4] -gt 1.001){
            $viewBmp=New-Object System.Drawing.Bitmap -ArgumentList ([int][Math]::Max(1,[int][Math]::Round($vrZ[2]))),([int][Math]::Max(1,[int][Math]::Round($vrZ[3])))
            $vg=[System.Drawing.Graphics]::FromImage($viewBmp)
            try {
                $srcRZ=New-Object System.Drawing.RectangleF -ArgumentList ([float]$vrZ[0]),([float]$vrZ[1]),([float]$vrZ[2]),([float]$vrZ[3])
                $dstRZ=New-Object System.Drawing.RectangleF -ArgumentList 0.0,0.0,([float]$vrZ[2]),([float]$vrZ[3])
                $vg.DrawImage($bmp,$dstRZ,$srcRZ,[System.Drawing.GraphicsUnit]::Pixel)
            } finally { $vg.Dispose() }
            $cvs.Image=$viewBmp
            try { $bmp.Dispose() } catch {}
        } else {
            $cvs.Image=$bmp
        }
        if($old){ try { $old.Dispose() } catch {} }
        $scale=[Math]::Min([double]$cvs.ClientSize.Width/[double]$L.W,[double]$cvs.ClientSize.Height/[double]$L.H)
        $L.PreviewScale=$scale; $script:SgCanvasScale=$scale
        # v0.3.46 fix (user: 'text nearly hidden above Paint mask'): the hint
        # texts grew long enough to WRAP inside the 18px status label - the
        # second line rendered half-clipped. Short one-line hints only; the
        # no-subject case shows its message INSTEAD of the subject coords.
        $hintText='drag = move, corner grip = resize'
        if($L.PaintMode){ $hintText='paint: mark the area to repaint' }
        if($L.PaintMode -and $L.Fill -and $L.Erase){ $hintText='fill-erase: click a leaked region to un-fill it' }
        elseif($L.PaintMode -and $L.Fill){ $hintText='fill: click a region to mask it' }
        # v0.3.46: the status line no longer carries the 'no subject yet'
        # sentence - that guidance is drawn inside the canvas now. Zoom
        # shows whenever it is active.
        $zoomTxt=''
        if($L.Zoom -gt 1.001){ $zoomTxt=('   |   zoom {0}%' -f [int][Math]::Round($L.Zoom*100)) }
        if($L.Subject){
            $xyStatus.Text=('Canvas {0} x {1} px   |   subject {2},{3} {4}x{5}   |   {6}{7}' -f $L.W,$L.H,$L.SX,$L.SY,$L.SW,$L.SH,$hintText,$zoomTxt)
        } else {
            $xyStatus.Text=('Canvas {0} x {1} px{2}' -f $L.W,$L.H,$zoomTxt)
        }
    }
    function Set-SgSubject([System.Drawing.Image]$img) {
        if($L.Subject){ try { $L.Subject.Dispose() } catch {} }
        $L.Subject=$img
        Fit-SgSubject
        Update-SgPreview
    }
    # v0.3.46 (live crash fix): the old handlers called the static Image
    # clone overload (NOT a static method in PS 5.1) to
    # re-fit the subject after a canvas-size or preset change - every click
    # on those threw 'does not contain a method named Clone'. Refitting is
    # pure geometry on the existing image, so no clone is needed at all.
    function Fit-SgSubject {
        if(-not $L.Subject){ return }
        $img=$L.Subject
        $fitS=[Math]::Min([double]$L.W/$img.Width,[double]$L.H/$img.Height)
        $L.SW=[Math]::Min($L.W,[int][Math]::Round($img.Width*$fitS))
        $L.SH=[Math]::Min($L.H,[int][Math]::Round($img.Height*$fitS))
        $L.SX=[int][Math]::Max(0,[Math]::Round(($L.W-$L.SW)/2.0))
        $L.SY=[int][Math]::Max(0,[Math]::Round(($L.H-$L.SH)/2.0))
        $xBox.Text=[string]$L.SX; $yBox.Text=[string]$L.SY; $swBox.Text=[string]$L.SW; $shBox.Text=[string]$L.SH
    }
    # --- v0.3.46 PAINTED MASK --------------------------------------------
    # The rect masks cannot isolate hair around a face: any subject box
    # covering the hair covers the face too, and high strengths re-imagine
    # it (user report: 'make her hair pink, but face changed too'). A
    # PAINTED mask marks the exact repaint region; the engine keeps every
    # unpainted pixel bit-exact. Engine semantics (CLI-verified): white =
    # repaint, black = keep. Edges are HARD: brush circles are stamped
    # WITHOUT anti-aliasing - feathered masks quantize at latent
    # resolution and produce blocky artifacts (CLI-verified 2026-11-26).
    # v0.3.46 paint v2 - the FILL (magic wand) tool. Hair is the most common
    # inpaint target and stroking it pixel by pixel is tedious and patchy:
    # unpainted strands survive and mix with repainted ones. A click with
    # 'Fill area' floods the connected region of similar color into the mask
    # (then the edge grows by a quarter of the brush size). Pure-PS flood
    # fill over ~1M pixels would take seconds - this compiles a small C#
    # helper ONCE per process (first use pays ~300 ms, cached afterwards).
    if(-not $script:SgPaintTools){
        try {
            $script:SgPaintTools=Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
namespace SgPaint {
    public static class Tools {
        // Flood fill from (sx,sy): every connected pixel within tol (per
        // channel) of the seed color is marked WHITE in the mask. BFS with
        // an explicit stack; tolerance failing pixels stop the spread.
        public static int FloodFill(Bitmap src, Bitmap mask, int sx, int sy, int tol) {
            int w=src.Width, h=src.Height;
            if(sx<0||sy<0||sx>=w||sy>=h) return 0;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData sd=src.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            BitmapData md=mask.LockBits(r,ImageLockMode.ReadWrite,PixelFormat.Format32bppArgb);
            try {
                int stride=Math.Abs(sd.Stride);
                byte[] s=new byte[stride*h]; Marshal.Copy(sd.Scan0,s,0,s.Length);
                byte[] m=new byte[stride*h]; Marshal.Copy(md.Scan0,m,0,m.Length);
                int si=sy*stride+sx*4;
                int r0=s[si+2], g0=s[si+1], b0=s[si];
                bool[] seen=new bool[w*h];
                int[] stack=new int[w*h]; int top=0;
                stack[top++]=sy*w+sx; seen[sy*w+sx]=true;
                int count=0;
                while(top>0){
                    int p=stack[--top]; int px=p%w, py=p/w;
                    int bi=py*stride+px*4;
                    int dr=s[bi+2]-r0, dg=s[bi+1]-g0, db=s[bi]-b0;
                    if(dr<0)dr=-dr; if(dg<0)dg=-dg; if(db<0)db=-db;
                    if(dr>tol||dg>tol||db>tol) continue;
                    m[bi]=255; m[bi+1]=255; m[bi+2]=255; m[bi+3]=255; count++;
                    if(px>0 && !seen[p-1]){ seen[p-1]=true; stack[top++]=p-1; }
                    if(px<w-1 && !seen[p+1]){ seen[p+1]=true; stack[top++]=p+1; }
                    if(py>0 && !seen[p-w]){ seen[p-w]=true; stack[top++]=p-w; }
                    if(py<h-1 && !seen[p+w]){ seen[p+w]=true; stack[top++]=p+w; }
                }
                Marshal.Copy(m,0,md.Scan0,m.Length);
                return count;
            } finally { src.UnlockBits(sd); mask.UnlockBits(md); }
        }
        // Grow the white mask by rad pixels (square kernel, separable
        // passes = fast). Hard edges only - same rule as the brush.
        // Stamp the mask's white region as OPAQUE WHITE into dst (fill path).
        // See StampBlack for why this is a pixel loop rather than GDI+.
        public static void StampWhite(Bitmap dst, Bitmap mask) {
            int w=dst.Width, h=dst.Height;
            if(mask.Width!=w||mask.Height!=h) return;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData dd=dst.LockBits(r,ImageLockMode.ReadWrite,PixelFormat.Format32bppArgb);
            BitmapData md=mask.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            try {
                int stride=Math.Abs(dd.Stride); int len=stride*h;
                byte[] d=new byte[len]; byte[] m=new byte[len];
                Marshal.Copy(dd.Scan0,d,0,len); Marshal.Copy(md.Scan0,m,0,len);
                for(int i=0;i<len;i+=4){
                    if(m[i]>127){ d[i]=255; d[i+1]=255; d[i+2]=255; d[i+3]=255; }
                }
                Marshal.Copy(d,0,dd.Scan0,len);
            } finally { dst.UnlockBits(dd); mask.UnlockBits(md); }
        }
        // Stamp the mask's white region as OPAQUE BLACK into dst (used by
        // flood-erase). Deliberately a pixel loop, NOT a DrawImage+ColorMatrix:
        // the matrix path proved unreliable here (identity-row leaks drew the
        // whole scratch, zeroed rows silently drew nothing).
        public static void StampBlack(Bitmap dst, Bitmap mask) {
            int w=dst.Width, h=dst.Height;
            if(mask.Width!=w||mask.Height!=h) return;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData dd=dst.LockBits(r,ImageLockMode.ReadWrite,PixelFormat.Format32bppArgb);
            BitmapData md=mask.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            try {
                int stride=Math.Abs(dd.Stride); int len=stride*h;
                byte[] d=new byte[len]; byte[] m=new byte[len];
                Marshal.Copy(dd.Scan0,d,0,len); Marshal.Copy(md.Scan0,m,0,len);
                for(int i=0;i<len;i+=4){
                    if(m[i]>127){ d[i]=0; d[i+1]=0; d[i+2]=0; d[i+3]=255; }
                }
                Marshal.Copy(d,0,dd.Scan0,len);
            } finally { dst.UnlockBits(dd); mask.UnlockBits(md); }
        }
        // Shrink the white mask by rad pixels (erosion - inverse of
        // Dilate: a pixel stays white only when the whole window is white).
        // Used to pull the mask back off face edges after growing it.
        public static void Erode(Bitmap mask, int rad) {
            if(rad<1) return;
            int w=mask.Width, h=mask.Height;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData md=mask.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            int stride=Math.Abs(md.Stride);
            byte[] src=new byte[stride*h]; Marshal.Copy(md.Scan0,src,0,src.Length);
            mask.UnlockBits(md);
            byte[] tmp=new byte[src.Length];
            for(int y=0;y<h;y++){
                int row=y*stride;
                for(int x=0;x<w;x++){
                    int x0=Math.Max(0,x-rad), x1=Math.Min(w-1,x+rad); bool hole=false;
                    for(int xx=x0;xx<=x1;xx++){ if(src[row+xx*4]<=127){hole=true;break;} }
                    if(!hole){ int bi=row+x*4; tmp[bi]=255; tmp[bi+1]=255; tmp[bi+2]=255; tmp[bi+3]=255; }
                }
            }
            byte[] dst=new byte[src.Length];
            for(int y=0;y<h;y++){
                int row=y*stride;
                for(int x=0;x<w;x++){
                    int y0=Math.Max(0,y-rad), y1=Math.Min(h-1,y+rad); bool hole=false;
                    for(int yy=y0;yy<=y1;yy++){ if(tmp[yy*stride+x*4]<=127){hole=true;break;} }
                    if(!hole){ int bi=row+x*4; dst[bi]=255; dst[bi+1]=255; dst[bi+2]=255; dst[bi+3]=255; }
                }
            }
            Bitmap outE=new Bitmap(w,h);
            BitmapData oe=outE.LockBits(r,ImageLockMode.WriteOnly,PixelFormat.Format32bppArgb);
            Marshal.Copy(dst,0,oe.Scan0,dst.Length);
            outE.UnlockBits(oe);
            using(Graphics g=Graphics.FromImage(mask)){
                // CRITICAL: the rebuilt bitmap has TRANSPARENT pixels where the
                // mask is black - DrawImage OVERLAYS and never erases, so without
                // a clear the original white pixels survive (Erode did nothing).
                g.Clear(Color.Black);
                g.DrawImage(outE,0,0);
            }
            outE.Dispose();
        }
        public static void Dilate(Bitmap mask, int rad) {
            if(rad<1) return;
            int w=mask.Width, h=mask.Height;
            Rectangle r=new Rectangle(0,0,w,h);
            BitmapData md=mask.LockBits(r,ImageLockMode.ReadOnly,PixelFormat.Format32bppArgb);
            int stride=Math.Abs(md.Stride);
            byte[] src=new byte[stride*h]; Marshal.Copy(md.Scan0,src,0,src.Length);
            mask.UnlockBits(md);
            byte[] tmp=new byte[src.Length];
            for(int y=0;y<h;y++){
                int row=y*stride;
                for(int x=0;x<w;x++){
                    int x0=Math.Max(0,x-rad), x1=Math.Min(w-1,x+rad); bool hit=false;
                    for(int xx=x0;xx<=x1;xx++){ if(src[row+xx*4]>127){hit=true;break;} }
                    if(hit){ int bi=row+x*4; tmp[bi]=255; tmp[bi+1]=255; tmp[bi+2]=255; tmp[bi+3]=255; }
                }
            }
            byte[] dst=new byte[src.Length];
            for(int y=0;y<h;y++){
                int row=y*stride;
                for(int x=0;x<w;x++){
                    int y0=Math.Max(0,y-rad), y1=Math.Min(h-1,y+rad); bool hit=false;
                    for(int yy=y0;yy<=y1;yy++){ if(tmp[yy*stride+x*4]>127){hit=true;break;} }
                    if(hit){ int bi=row+x*4; dst[bi]=255; dst[bi+1]=255; dst[bi+2]=255; dst[bi+3]=255; }
                }
            }
            Bitmap outB=new Bitmap(w,h);
            BitmapData od=outB.LockBits(r,ImageLockMode.WriteOnly,PixelFormat.Format32bppArgb);
            Marshal.Copy(dst,0,od.Scan0,dst.Length);
            outB.UnlockBits(od);
            using(Graphics g=Graphics.FromImage(mask)){
                // Same overlay rule as Erode: clear first, then draw - the
                // result bitmap is transparent where the mask stays black.
                g.Clear(Color.Black);
                g.DrawImage(outB,0,0);
            }
            outB.Dispose();
        }
    }
}
'@ -ReferencedAssemblies 'System.Drawing' -PassThru
        } catch { $script:SgPaintTools=$null; Show-SgHelperBlocked 'the Fill tool in the Layout editor' }
    }
    function New-SgPaintBmp {
        if($L.PaintBmp){ try { $L.PaintBmp.Dispose() } catch {} }
        $L.PaintBmp=New-Object System.Drawing.Bitmap $L.W,$L.H
        $pg=[System.Drawing.Graphics]::FromImage($L.PaintBmp)
        try { $pg.Clear([System.Drawing.Color]::Black) } finally { $pg.Dispose() }
        $L.HasPaint=$false
    }
    # --- v0.3.46 paint v3: ONE STEP BACK ----------------------------------
    # Every paint operation (stroke, fill click, clear) pushes a snapshot of
    # the mask FIRST; 'Step back' restores it. Full-resolution bitmap
    # copies, capped at 15 (~4 MB each at 1360x768, disposed on close).
    function Push-SgUndo {
        try {
            $snap=$null
            if($L.PaintBmp){ $snap=New-Object System.Drawing.Bitmap -ArgumentList $L.PaintBmp }
            [void]$L.Undo.Add($snap)
            while($L.Undo.Count -gt 15){
                $oldU=$L.Undo[0]
                if($oldU){ try { $oldU.Dispose() } catch {} }
                $L.Undo.RemoveAt(0)
            }
        } catch {}
    }
    function Pop-SgUndo {
        if($L.Undo.Count -eq 0){ return $false }
        $snap=$L.Undo[$L.Undo.Count-1]; $L.Undo.RemoveAt($L.Undo.Count-1)
        try {
            if($snap){
                if(-not $L.PaintBmp){ New-SgPaintBmp }
                $pgU=[System.Drawing.Graphics]::FromImage($L.PaintBmp)
                try { $pgU.Clear([System.Drawing.Color]::Black); $pgU.DrawImage($snap,0,0,$L.W,$L.H) } finally { $pgU.Dispose() }
                try { $snap.Dispose() } catch {}
            } else {
                if($L.PaintBmp){ try { $L.PaintBmp.Dispose() } catch {} }
                $L.PaintBmp=$null
            }
            return $true
        } catch { try { if($snap){ $snap.Dispose() } } catch {}; return $false }
    }
    function Resize-SgPaint {
        if($L.PaintBmp -and ($L.PaintBmp.Width -ne $L.W -or $L.PaintBmp.Height -ne $L.H)){
            $oldB=$L.PaintBmp
            $L.PaintBmp=New-Object System.Drawing.Bitmap $L.W,$L.H
            $pg=[System.Drawing.Graphics]::FromImage($L.PaintBmp)
            try { $pg.Clear([System.Drawing.Color]::Black); $pg.DrawImage($oldB,0,0,$L.W,$L.H) } finally { $pg.Dispose() }
            try { $oldB.Dispose() } catch {}
        }
    }
    function Paint-SgStroke([int]$x0,[int]$y0,[int]$x1,[int]$y1) {
        if(-not $L.PaintBmp){ New-SgPaintBmp }
        $strokeCol=if($L.Erase){ [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }
        $br=New-Object System.Drawing.SolidBrush($strokeCol)
        $pg=[System.Drawing.Graphics]::FromImage($L.PaintBmp)
        try {
            $pg.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::None
            $r=[Math]::Max(1,[int][Math]::Round($brushNum.Value/2.0))
            $dx=$x1-$x0; $dy=$y1-$y0
            $dist=[Math]::Sqrt([Math]::Max(1.0,[double]($dx*$dx+$dy*$dy)))
            $step=[Math]::Max(1.0,$r*0.5)
            $n=[int][Math]::Ceiling($dist/$step)
            for($i=0;$i -le $n;$i++){
                $t=if($n -gt 0){ $i/[double]$n } else { 0.0 }
                $px=[int][Math]::Round($x0+$dx*$t); $py=[int][Math]::Round($y0+$dy*$t)
                $pg.FillEllipse($br,$px-$r,$py-$r,2*$r,2*$r)
            }
        } finally { $pg.Dispose(); $br.Dispose() }
    }
    # Cheap authoritative check at commit time: does the mask still contain
    # ANY white (repaint) pixel? An all-black mask would silently keep the
    # whole image (the same no-op trap as the full-canvas 'Only the scene').
    function Test-SgPaintHasWhite {
        if(-not $L.PaintBmp){ return $false }
        $lockRect=New-Object System.Drawing.Rectangle -ArgumentList 0,0,$L.PaintBmp.Width,$L.PaintBmp.Height
        $bd=$L.PaintBmp.LockBits($lockRect,[System.Drawing.Imaging.ImageLockMode]::ReadOnly,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        try {
            $bufLen=[Math]::Abs([int]$bd.Stride)*$L.PaintBmp.Height
            $buf=New-Object byte[] $bufLen
            [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0,$buf,0,$bufLen)
            for($i=0;$i -lt $bufLen;$i+=4){ if($buf[$i] -gt 127){ return $true } }
            return $false
        } finally { try { $L.PaintBmp.UnlockBits($bd) } catch {} }
    }
    function Read-SgSubjectBox([ref]$val,$boxText,[int]$lo,[int]$hi) {
        $v=0
        if([int]::TryParse($boxText.Trim(),[ref]$v)){ if($v -lt $lo){$v=$lo}; if($v -gt $hi){$v=$hi}; $val.Value=$v; return $true }
        return $false
    }
    function Apply-SgSubjectBoxes {
        $bx=[ref]$L.SX; $by=[ref]$L.SY; $bw=[ref]$L.SW; $bh=[ref]$L.SH
        if(Read-SgSubjectBox $bx $xBox.Text 0 ([Math]::Max(0,$L.W-16))){ $xBox.Text=[string]$L.SX }
        if(Read-SgSubjectBox $by $yBox.Text 0 ([Math]::Max(0,$L.H-16))){ $yBox.Text=[string]$L.SY }
        if(Read-SgSubjectBox $bw $swBox.Text 16 $L.W){ $swBox.Text=[string]$L.SW }
        if(Read-SgSubjectBox $bh $shBox.Text 16 $L.H){ $shBox.Text=[string]$L.SH }
        Update-SgPreview
    }
    # --- canvas size + presets -------------------------------------------
    $presCombo=New-Object System.Windows.Forms.ComboBox; $presCombo.DropDownStyle='DropDownList'
    foreach($pr in @('16:9  -  1360 x 768','9:16  -  768 x 1360','1:1  -  1024 x 1024','4:3  -  1024 x 768','3:4  -  768 x 1024','3:2  -  1200 x 800')){[void]$presCombo.Items.Add($pr)}
    $presCombo.Location=New-Object System.Drawing.Point(592,12); $presCombo.Size=New-Object System.Drawing.Size(290,23)
    $presCombo.BackColor=$cPanel; $presCombo.ForeColor=$cText
    $g.Controls.Add($presCombo); Set-SgComboTheme $presCombo $g
    $presCombo.Add_SelectedIndexChanged({
        $m=([string]$presCombo.SelectedItem) -match '(\d+)\s*x\s*(\d+)'
        if($m){
            $L.W=[int]$Matches[1]; $L.H=[int]$Matches[2]
            $wBox.Text=[string]$L.W; $hBox.Text=[string]$L.H
            Resize-SgPaint; Fit-SgSubject; Update-SgPreview
        }
    })
    $wLbl=New-Object System.Windows.Forms.Label; $wLbl.Text='Width'; $wLbl.Location=New-Object System.Drawing.Point(592,44); $wLbl.Size=New-Object System.Drawing.Size(80,20); $wLbl.ForeColor=$cMuted; $g.Controls.Add($wLbl)
    $hLbl=New-Object System.Windows.Forms.Label; $hLbl.Text='Height'; $hLbl.Location=New-Object System.Drawing.Point(748,44); $hLbl.Size=New-Object System.Drawing.Size(80,20); $hLbl.ForeColor=$cMuted; $g.Controls.Add($hLbl)
    $wBox=New-Object System.Windows.Forms.TextBox; $wBox.Location=New-Object System.Drawing.Point(592,64); $wBox.Size=New-Object System.Drawing.Size(120,23); $wBox.Text=[string]$L.W; $wBox.BackColor=$cPanel; $wBox.ForeColor=$cText; $g.Controls.Add($wBox)
    $hBox=New-Object System.Windows.Forms.TextBox; $hBox.Location=New-Object System.Drawing.Point(748,64); $hBox.Size=New-Object System.Drawing.Size(120,23); $hBox.Text=[string]$L.H; $hBox.BackColor=$cPanel; $hBox.ForeColor=$cText; $g.Controls.Add($hBox)
    $sizeErr=New-Object System.Windows.Forms.Label; $sizeErr.Location=New-Object System.Drawing.Point(592,88); $sizeErr.Size=New-Object System.Drawing.Size(290,18); $sizeErr.ForeColor=[System.Drawing.Color]::FromArgb(214,120,96); $g.Controls.Add($sizeErr)
    $sizeBtn=New-Object System.Windows.Forms.Button; $sizeBtn.Text='Set canvas size'; $sizeBtn.Location=New-Object System.Drawing.Point(592,110); $sizeBtn.Size=New-Object System.Drawing.Size(150,26)
    $g.Controls.Add($sizeBtn)
    $sizeBtn.Add_Click({
        $nw=0; $nh=0
        if([int]::TryParse($wBox.Text,[ref]$nw) -and [int]::TryParse($hBox.Text,[ref]$nh) -and (Test-SgImageDimension $nw) -and (Test-SgImageDimension $nh)){
            $L.W=$nw; $L.H=$nh; $sizeErr.Text=''
            Resize-SgPaint; Fit-SgSubject; Update-SgPreview
        } else { $sizeErr.Text='Both must be 64-8192, multiple of 16.' }
    })
    # --- background -------------------------------------------------------
    $bgTitle=New-Object System.Windows.Forms.Label; $bgTitle.Text='BACKGROUND'; $bgTitle.Location=New-Object System.Drawing.Point(592,146); $bgTitle.Size=New-Object System.Drawing.Size(290,20); $bgTitle.ForeColor=$cMuted; $g.Controls.Add($bgTitle)
    $bgBtn=New-Object System.Windows.Forms.Button; $bgBtn.Text='Background image...'; $bgBtn.Location=New-Object System.Drawing.Point(592,168); $bgBtn.Size=New-Object System.Drawing.Size(140,26); $g.Controls.Add($bgBtn)
    $bgColorBtn=New-Object System.Windows.Forms.Button; $bgColorBtn.Text='Solid color...'; $bgColorBtn.Location=New-Object System.Drawing.Point(742,168); $bgColorBtn.Size=New-Object System.Drawing.Size(140,26); $g.Controls.Add($bgColorBtn)
    $bgBtn.Add_Click({
        $ofd=New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title='Import background image'; $ofd.Filter='Images (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp|All files (*.*)|*.*'
        if($ofd.ShowDialog($g) -eq [System.Windows.Forms.DialogResult]::OK){
            $img=[System.Drawing.Image]::FromFile($ofd.FileName)
            if($L.BgImage){ try { $L.BgImage.Dispose() } catch {} }
            $L.BgImage=$img
            Update-SgPreview
        }
        $ofd.Dispose()
    })
    $bgColorBtn.Add_Click({
        $cd=New-Object System.Windows.Forms.ColorDialog
        $cd.FullOpen=$true
        if($cd.ShowDialog($g) -eq [System.Windows.Forms.DialogResult]::OK){
            if($L.BgImage){ try { $L.BgImage.Dispose() } catch {} }
            $L.BgImage=$null; $L.BgColor=$cd.Color
            Update-SgPreview
        }
        $cd.Dispose()
    })
    # --- subject ----------------------------------------------------------
    $subTitle=New-Object System.Windows.Forms.Label; $subTitle.Text='SUBJECT (draggable on the canvas)'; $subTitle.Location=New-Object System.Drawing.Point(592,206); $subTitle.Size=New-Object System.Drawing.Size(290,20); $subTitle.ForeColor=$cMuted; $g.Controls.Add($subTitle)
    $subBtn=New-Object System.Windows.Forms.Button; $subBtn.Text='Import subject...'; $subBtn.Location=New-Object System.Drawing.Point(592,228); $subBtn.Size=New-Object System.Drawing.Size(140,26); $g.Controls.Add($subBtn)
    $subSelBtn=New-Object System.Windows.Forms.Button; $subSelBtn.Text='Use selected picture'; $subSelBtn.Location=New-Object System.Drawing.Point(592,258); $subSelBtn.Size=New-Object System.Drawing.Size(140,26); $g.Controls.Add($subSelBtn)
    # v0.3.46 (demo/UX): the most common subject IS a generated image - load
    # the picture selected in the 'Generated images' list without any file
    # dialog. Read as bytes into a MemoryStream so the source file is not
    # locked while the layout is being edited.
    $subSelBtn.Add_Click({
        try {
            $selPath=''
            if($SourceList -and $SourceList.SelectedItem){ $selPath=[string]$SourceList.SelectedItem }
            if(-not $selPath){ [System.Windows.Forms.MessageBox]::Show($g,'Select a picture in the Generated images list first (the list on the right side of the main window).','Layout editor')|Out-Null; return }
            $selAbs=Get-AbsoluteAppPath $selPath
            if(-not (Test-Path -LiteralPath $selAbs -PathType Leaf)){ [System.Windows.Forms.MessageBox]::Show($g,'The selected picture could not be found on disk.','Layout editor')|Out-Null; return }
            $bytesS=[System.IO.File]::ReadAllBytes($selAbs)
            $msS=New-Object System.IO.MemoryStream(,$bytesS)
            $imgS=[System.Drawing.Image]::FromStream($msS)
            if($imgS){ $msS.Position=0; $copyS=New-Object System.Drawing.Bitmap $imgS; $imgS.Dispose(); $msS.Dispose(); Set-SgSubject $copyS }
        } catch { [System.Windows.Forms.MessageBox]::Show($g,('Could not load the selected picture: '+$_.Exception.Message),'Layout editor')|Out-Null }
    })
    $subFullBtn=New-Object System.Windows.Forms.Button; $subFullBtn.Text='Fit full canvas'; $subFullBtn.Location=New-Object System.Drawing.Point(742,228); $subFullBtn.Size=New-Object System.Drawing.Size(140,26); $g.Controls.Add($subFullBtn)
    $subBtn.Add_Click({
        $ofd=New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title='Import subject image (a generated picture, a cutout, any photo)'; $ofd.Filter='Images (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp|All files (*.*)|*.*'
        if($ofd.ShowDialog($g) -eq [System.Windows.Forms.DialogResult]::OK){
            Set-SgSubject ([System.Drawing.Image]::FromFile($ofd.FileName))
        }
        $ofd.Dispose()
    })
    $subFullBtn.Add_Click({
        Fit-SgSubject; Update-SgPreview
    })
    $subXYLbl=New-Object System.Windows.Forms.Label; $subXYLbl.Text='X'; $subXYLbl.Location=New-Object System.Drawing.Point(592,300); $subXYLbl.Size=New-Object System.Drawing.Size(16,20); $subXYLbl.ForeColor=$cMuted; $g.Controls.Add($subXYLbl)
    $xBox=New-Object System.Windows.Forms.TextBox; $xBox.Location=New-Object System.Drawing.Point(610,298); $xBox.Size=New-Object System.Drawing.Size(58,23); $xBox.BackColor=$cPanel; $xBox.ForeColor=$cText; $g.Controls.Add($xBox)
    $subYLbl=New-Object System.Windows.Forms.Label; $subYLbl.Text='Y'; $subYLbl.Location=New-Object System.Drawing.Point(678,300); $subYLbl.Size=New-Object System.Drawing.Size(16,20); $subYLbl.ForeColor=$cMuted; $g.Controls.Add($subYLbl)
    $yBox=New-Object System.Windows.Forms.TextBox; $yBox.Location=New-Object System.Drawing.Point(696,298); $yBox.Size=New-Object System.Drawing.Size(58,23); $yBox.BackColor=$cPanel; $yBox.ForeColor=$cText; $g.Controls.Add($yBox)
    $subWLbl=New-Object System.Windows.Forms.Label; $subWLbl.Text='W'; $subWLbl.Location=New-Object System.Drawing.Point(764,300); $subWLbl.Size=New-Object System.Drawing.Size(16,20); $subWLbl.ForeColor=$cMuted; $g.Controls.Add($subWLbl)
    $swBox=New-Object System.Windows.Forms.TextBox; $swBox.Location=New-Object System.Drawing.Point(782,298); $swBox.Size=New-Object System.Drawing.Size(46,23); $swBox.BackColor=$cPanel; $swBox.ForeColor=$cText; $g.Controls.Add($swBox)
    $subHLbl=New-Object System.Windows.Forms.Label; $subHLbl.Text='H'; $subHLbl.Location=New-Object System.Drawing.Point(838,300); $subHLbl.Size=New-Object System.Drawing.Size(16,20); $subHLbl.ForeColor=$cMuted; $g.Controls.Add($subHLbl)
    $shBox=New-Object System.Windows.Forms.TextBox; $shBox.Location=New-Object System.Drawing.Point(856,298); $shBox.Size=New-Object System.Drawing.Size(46,23); $shBox.BackColor=$cPanel; $shBox.ForeColor=$cText; $g.Controls.Add($shBox)
    $appBtn=New-Object System.Windows.Forms.Button; $appBtn.Text='Apply'; $appBtn.Location=New-Object System.Drawing.Point(592,328); $appBtn.Size=New-Object System.Drawing.Size(80,26); $g.Controls.Add($appBtn)
    $appBtn.Add_Click({ Apply-SgSubjectBoxes })
    foreach($bb in @($xBox,$yBox,$swBox,$shBox)){ $bb.Add_KeyDown({ if($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter){ Apply-SgSubjectBoxes } }) }
    # --- inpaint mode + strength + commit ----------------------------------
    # v0.3.46 INPAINT: the mask can keep the SUBJECT (repaint the scene) or
    # keep the REST (change the subject - the user's imagined use: 'make the
    # dragon into an eagle'). Masked repaint always runs at strength 1.0
    # (CLI-verified: 0.75/0.85 with a mask leave the flat init prior or
    # produce blocky mosaic latents; 1.0 is clean and prompt-true), so the
    # strength box only applies to the plain img2img path (no mask).
    $modeLbl=New-Object System.Windows.Forms.Label; $modeLbl.Text='What should the engine repaint?'; $modeLbl.Location=New-Object System.Drawing.Point(592,360); $modeLbl.Size=New-Object System.Drawing.Size(300,18); $modeLbl.ForeColor=$cMuted; $g.Controls.Add($modeLbl)
    $modeAll=New-Object System.Windows.Forms.RadioButton; $modeAll.Text='Everything - one full scene (recommended)'; $modeAll.Location=New-Object System.Drawing.Point(592,380); $modeAll.Size=New-Object System.Drawing.Size(300,20); $modeAll.ForeColor=$cText; $modeAll.Checked=$true; $g.Controls.Add($modeAll)
    $modeSub=New-Object System.Windows.Forms.RadioButton; $modeSub.Text='Only the subject (keep the rest, pixel-exact)'; $modeSub.Location=New-Object System.Drawing.Point(592,400); $modeSub.Size=New-Object System.Drawing.Size(300,20); $modeSub.ForeColor=$cText; $g.Controls.Add($modeSub)
    $modeBg=New-Object System.Windows.Forms.RadioButton; $modeBg.Text='Only the scene around the subject (subject kept)'; $modeBg.Location=New-Object System.Drawing.Point(592,420); $modeBg.Size=New-Object System.Drawing.Size(300,20); $modeBg.ForeColor=$cText; $g.Controls.Add($modeBg)
    $strLbl=New-Object System.Windows.Forms.Label; $strLbl.Text='Strength (background fill always runs at 1.0)'; $strLbl.Location=New-Object System.Drawing.Point(592,444); $strLbl.Size=New-Object System.Drawing.Size(300,18); $strLbl.ForeColor=$cMuted; $g.Controls.Add($strLbl)
    $strBox=New-Object System.Windows.Forms.TextBox; $strBox.Location=New-Object System.Drawing.Point(592,464); $strBox.Size=New-Object System.Drawing.Size(80,23); $strBox.Text='0.85'; $strBox.BackColor=$cPanel; $strBox.ForeColor=$cText; $g.Controls.Add($strBox)
    $edTip=New-Object System.Windows.Forms.ToolTip; $edTip.AutoPopDelay=300000; $edTip.SetToolTip($strBox,'0.7-0.8 keeps the subject pose while the prompt transforms it.'+"`r`n"+'Background-fill passes always run at 1.0.'); Add-SgTipDispose $edTip $strBox
    # v0.3.46: the strength slider shapes subject-change passes too (pose
    # preservation) - only the background-fill pass is forced to 1.0.
    # Qwen audit finding 6: no auto-rewrite on radio change - it destroyed
    # typed values and the restored strength on every radio toggle.
    $useBtn=New-Object System.Windows.Forms.Button; $useBtn.Text='Use as init image'; $useBtn.Location=New-Object System.Drawing.Point(592,494); $useBtn.Size=New-Object System.Drawing.Size(150,30); $g.Controls.Add($useBtn)
    $useBtn.Add_Click({
        if(-not $L.Subject -and -not $L.BgImage){ [System.Windows.Forms.MessageBox]::Show($g,'Import a background or a subject first.','Layout editor')|Out-Null; return }
        $fs=0.0
        if(-not (ConvertTo-SgDouble $strBox.Text ([ref]$fs)) -or [double]::IsNaN($fs) -or $fs -lt 0.05){ $fs=0.05 }; if($fs -gt 0.95){ $fs=0.95 }
        $strBox.Text=([Math]::Round($fs,2)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        New-Item -ItemType Directory -Path (Join-Path $script:AppRoot 'layouts') -Force | Out-Null
        # v0.3.46 fix (2026-11-27): millisecond stamps - two layouts armed
        # within the same second no longer overwrite each other's files.
        $stamp=Get-Date -Format 'yyyyMMdd_HHmmssfff'
        $outPath=Join-Path $script:AppRoot ('layouts\layout-'+$stamp+'.png')
        # Rebuild at FULL resolution for the file (same pixels as the
        # preview and the fill tool - one composite builder for all three).
        $bmp=New-SgCompositeBmp
        try { $bmp.Save($outPath,[System.Drawing.Imaging.ImageFormat]::Png) } finally { $bmp.Dispose() }
        # v0.3.46: record whether the background was a FLAT COLOR. The
        # steering text then tells the model to INVENT the scene around the
        # subject (live case: a solid dark background came back as a small
        # subject on a dark void - the model faithfully kept the void).
        $solidBg=$true
        if($L.BgImage){ $solidBg=$false }
        # Qwen audit finding 4: when the armed layout is RELOADED into the
        # editor, the composite comes back as the subject over a flat color,
        # which would mark a real photo background as 'flat canvas'. The
        # saved SolidBg flag is authoritative in that case.
        if(-not $L.BgImage -and $L.ContainsKey('SolidBgSaved')){ $solidBg=[bool]$L.SolidBgSaved }
        # v0.3.46 INPAINT: with a subject placed, also save a MASK next to
        # the layout. Engine semantics verified on the live model (CLI test,
        # 2026-11-26): white = repaint, black = KEEP (pixel-exact); plain
        # --mask needs no --control-type inpaint / control model; strengths
        # below 1.0 leave the flat init prior or blocky latents, so masked
        # runs always pass strength 1.0.
        # Mode: 'subject' = white subject box, black everywhere else (change
        # the subject, keep the rest); 'background' = white background, black
        # subject box (keep the subject, repaint the scene around it).
        $maskPath=$null; $mask2Path=$null
        $inpaintMode='all'
        if($modeSub.Checked){ $inpaintMode='subject' } elseif($modeBg.Checked){ $inpaintMode='background' } else { $inpaintMode='all' }
        if($inpaintMode -ne 'all' -and -not $L.Subject){ $inpaintMode='all' }  # subject modes need a subject box
        # v0.3.46 PAINTED MASK: when 'Paint mask' is checked, the painted
        # strokes ARE the mask (white = repaint, black = keep). The mode
        # radios are disabled while painting, so painting wins over them;
        # DIRECT detection and rect masks are skipped below.
        if($L.PaintMode){
            if(-not (Test-SgPaintHasWhite)){ [System.Windows.Forms.MessageBox]::Show($g,"Paint the area to repaint first (drag on the canvas with 'Paint mask' checked), or uncheck it to use the mode radios.",'Layout editor')|Out-Null; return }
            $inpaintMode='painted'
        }
        # v0.3.46 DIRECT mode: a subject that fills (nearly) the WHOLE canvas
        # is used AS THE PICTURE - no flat-color canvas, no mask, no two-pass:
        # plain img2img at the slider strength. This is the flow the user
        # verified first ('husky -> dragon at 0.7, amazing'): the photo has
        # its own background, the prompt transforms the subject IN PLACE and
        # keeps the pose. Composing it onto a flat canvas only created the
        # void/card problems this mode avoids.
        $directMode=$false
        # Qwen audit finding 2: DIRECT is a variant of the 'Everything' mode
        # ONLY - it must never override an explicit 'Only the subject' or
        # 'Only the scene' choice (those NEED their mask even when the
        # subject fills the canvas).
        if($inpaintMode -eq 'all' -and $L.Subject -and $L.SX -le 4 -and $L.SY -le 4 -and ($L.SW -ge ($L.W - 8)) -and ($L.SH -ge ($L.H - 8))){
            $directMode=$true; $inpaintMode='direct'
        }
        # v0.3.46 fix (2026-11-27, user live report): an EXPLICIT 'Only the
        # scene' (background mode) with a subject box that covers (nearly)
        # the whole canvas is a SILENT NO-OP - the engine mask is black
        # everywhere (white = repaint, black = keep), so the image comes
        # back unchanged and the user thinks the feature is broken (live
        # case: the whole barn photo was imported as the subject). DIRECT
        # must not override an explicit choice (Qwen audit finding 2), so
        # instead WARN and let the user decide - with the correct flow named.
        $fullCanvasBox=($L.Subject -and $L.SX -le 4 -and $L.SY -le 4 -and ($L.SW -ge ($L.W - 8)) -and ($L.SH -ge ($L.H - 8)))
        if($inpaintMode -eq 'background' -and $fullCanvasBox){
            $r=[System.Windows.Forms.MessageBox]::Show($g,"The subject box covers the whole frame, so 'Only the scene' has nothing around it to repaint - the image would come back unchanged.`r`n`r`nTo change the surroundings of a photo that fills the whole canvas, use 'Everything' instead (it repaints the whole picture in place, keeping the composition).`r`n`r`nArm the layout anyway?",'Layout editor',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            if($r -ne [System.Windows.Forms.DialogResult]::Yes){ return }
        }
        # v0.3.46 fix (2026-11-27, deferred audit finding): SUBJECT-CHANGE
        # passes (pass 1 of 'Everything' with a subject, or 'Only the
        # subject') run at the slider strength CLAMPED 0.5-0.95 inside the
        # engine args - that used to happen silently, so the editor/sidecar
        # showed a raw value the engine never received. The clamp now
        # happens HERE, visibly: the stored strength IS the engine value.
        # ('direct' and subject-less 'all' are plain img2img: 0.05-0.95.)
        if($inpaintMode -eq 'subject' -or ($inpaintMode -eq 'all' -and $L.Subject) -or $inpaintMode -eq 'painted'){
            if($fs -lt 0.5){ $fs=0.5 }; if($fs -gt 0.95){ $fs=0.95 }
            $strBox.Text=([Math]::Round($fs,2)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        }
        if(-not $directMode -and $L.Subject -and $inpaintMode -ne 'painted'){
            $stamp0=$stamp
            # v0.3.46 FULL-SCENE 2-PASS: 'all' needs BOTH masks - pass 1
            # repaints the subject box (white), pass 2 repaints everything
            # around it (black box) from the pass-1 result. CLI-verified
            # chain: eagle + frisbee ended up in ONE continuous beach scene.
            if($inpaintMode -ne 'background'){
                $maskOut=Join-Path $script:AppRoot ('layouts\layout-'+$stamp0+'.mask.png')
                $mbmp=New-Object System.Drawing.Bitmap $L.W,$L.H
                $mgr=[System.Drawing.Graphics]::FromImage($mbmp)
                try {
                    $mgr.Clear([System.Drawing.Color]::Black)
                    $mgr.FillRectangle([System.Drawing.Brushes]::White,$L.SX,$L.SY,$L.SW,$L.SH)
                } finally { $mgr.Dispose() }
                $mbmp.Save($maskOut,[System.Drawing.Imaging.ImageFormat]::Png); $mbmp.Dispose()
                $maskPath=(Get-RelativeAppPath $maskOut)
            }
            if($inpaintMode -eq 'all' -or $inpaintMode -eq 'background'){
                $mask2Out=Join-Path $script:AppRoot ('layouts\layout-'+$stamp0+$(if($inpaintMode -eq 'all'){'.mask2.png'}else{'.mask.png'}))
                $mbmp2=New-Object System.Drawing.Bitmap $L.W,$L.H
                $mgr2=[System.Drawing.Graphics]::FromImage($mbmp2)
                try {
                    $mgr2.Clear([System.Drawing.Color]::White)
                    $mgr2.FillRectangle([System.Drawing.Brushes]::Black,$L.SX,$L.SY,$L.SW,$L.SH)
                } finally { $mgr2.Dispose() }
                $mbmp2.Save($mask2Out,[System.Drawing.Imaging.ImageFormat]::Png); $mbmp2.Dispose()
                if($inpaintMode -eq 'background'){ $maskPath=(Get-RelativeAppPath $mask2Out) } else { $mask2Path=(Get-RelativeAppPath $mask2Out) }
            }
        }
        # v0.3.46 paint: the painted strokes ARE the engine mask (white =
        # repaint, black = keep, saved at full canvas W/H - the same size as
        # the init PNG, which is what the engine expects).
        if($inpaintMode -eq 'painted'){
            $paintOut=Join-Path $script:AppRoot ('layouts\layout-'+$stamp+'.mask.png')
            try { $L.PaintBmp.Save($paintOut,[System.Drawing.Imaging.ImageFormat]::Png); $maskPath=(Get-RelativeAppPath $paintOut) } catch {}
        }
        $script:SgLayoutInit=@{ Path=(Get-RelativeAppPath $outPath); Strength=[Math]::Round($fs,2); SolidBg=$solidBg; Mask=$maskPath; Mask2=$mask2Path; MaskMode=$inpaintMode }
        Prune-SgLayoutFiles 20
        Update-SgLayoutLabel
        $g.Close()
    })
    # v0.3.48: optional fast draft. The CLI probe measured a 512 px
    # reference at ~1.9x the speed of a 1024 px one, with weaker framing /
    # background fidelity - full size stays the default for best identity.
    $refDraftChk=New-Object System.Windows.Forms.CheckBox; $refDraftChk.Text='512 px draft (faster)'; $refDraftChk.Location=New-Object System.Drawing.Point(680,464); $refDraftChk.Size=New-Object System.Drawing.Size(200,22); $refDraftChk.ForeColor=$cText; $g.Controls.Add($refDraftChk)
    # v0.3.48 REFERENCE EDIT: the new MOSS-Image edit path. Unlike -i
    # (img2img, which starts from this picture and repaints it), -r passes
    # the picture as a REFERENCE: identity, face and framing stay, and the
    # prompt describes the change. No strength and no mask are involved.
    # It works without --llm_vision (CLI-verified 2026-11-29); the engine
    # prints a text-only conditioning note, which is informational.
    $refBtn=New-Object System.Windows.Forms.Button; $refBtn.Text='Use as reference'; $refBtn.Location=New-Object System.Drawing.Point(752,494); $refBtn.Size=New-Object System.Drawing.Size(140,30); $g.Controls.Add($refBtn)
    $refBtn.Add_Click({
        New-Item -ItemType Directory -Path (Join-Path $script:AppRoot 'layouts') -Force | Out-Null
        $stamp=Get-Date -Format 'yyyyMMdd_HHmmssfff'
        # Keep the .ref.png suffix inside the layout-* family so the normal
        # 20-file pruner owns this file too (no orphaned reference copies).
        $useDraft=[bool]$refDraftChk.Checked
        $outPath=Join-Path $script:AppRoot ('layouts\layout-'+$stamp+$(if($useDraft){'.ref512.png'}else{'.ref.png'}))
        $bmp=$null
        try {
            $fullCanvas=($L.Subject -and $L.SX -le 4 -and $L.SY -le 4 -and ($L.SW -ge ($L.W-8)) -and ($L.SH -ge ($L.H-8)))
            if($L.Subject -and -not $L.BgImage -and $fullCanvas){
                # A picture fitted to the whole canvas is already the intended
                # reference: use its ORIGINAL pixels/resolution instead of a
                # canvas-sized copy (no letterbox bars, no needless upscale).
                $bmp=New-Object System.Drawing.Bitmap $L.Subject
            } elseif($L.Subject -or $L.BgImage){
                # A real composition: the reference is exactly what is on the
                # canvas (background + placed subject, same builder as preview/init).
                $bmp=New-SgCompositeBmp
            } else {
                # Nothing composed yet: the selected Generated image is the
                # obvious reference, so the editor works in one click.
                $selPath=''
                if($SourceList -and $SourceList.SelectedItem){ $selPath=[string]$SourceList.SelectedItem }
                if(-not $selPath){ [System.Windows.Forms.MessageBox]::Show($g,'Pick a picture in the Generated images list first, or import a background/subject above.','Layout editor')|Out-Null; return }
                $selAbs=Get-AbsoluteAppPath $selPath
                if(-not (Test-Path -LiteralPath $selAbs -PathType Leaf)){ [System.Windows.Forms.MessageBox]::Show($g,'The selected picture could not be found on disk.','Layout editor')|Out-Null; return }
                $bytesR=[System.IO.File]::ReadAllBytes($selAbs)
                $msR=New-Object System.IO.MemoryStream(,$bytesR)
                $imgR=[System.Drawing.Image]::FromStream($msR)
                try { $bmp=New-Object System.Drawing.Bitmap $imgR } finally { if($imgR){ $imgR.Dispose() }; $msR.Dispose() }
            }
            if(-not $bmp){ [System.Windows.Forms.MessageBox]::Show($g,'The reference picture could not be read.','Layout editor')|Out-Null; return }
            # 512 px draft: cap the LONG edge at 512, preserving aspect. The
            # probe measured ~1.9x faster sampling; framing/background can
            # drift, so this stays opt-in and full size is the default.
            if($useDraft -and ([Math]::Max($bmp.Width,$bmp.Height) -gt 512)){
                $scaleR=512.0/[double][Math]::Max($bmp.Width,$bmp.Height)
                $nwR=[Math]::Max(1,[int][Math]::Round($bmp.Width*$scaleR))
                $nhR=[Math]::Max(1,[int][Math]::Round($bmp.Height*$scaleR))
                $smallR=New-Object System.Drawing.Bitmap $nwR,$nhR
                try {
                    $sgR=[System.Drawing.Graphics]::FromImage($smallR)
                    try {
                        $sgR.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                        $sgR.PixelOffsetMode=[System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                        $sgR.DrawImage($bmp,0,0,$nwR,$nhR)
                    } finally { $sgR.Dispose() }
                } catch { $smallR.Dispose(); throw }
                $bmp.Dispose(); $bmp=$smallR
            }
            try { $bmp.Save($outPath,[System.Drawing.Imaging.ImageFormat]::Png) } finally { $bmp.Dispose() }
            $script:SgLayoutInit=@{ Path=(Get-RelativeAppPath $outPath); Strength=0; SolidBg=[bool](-not $L.BgImage); Mask=$null; Mask2=$null; MaskMode='reference' }
            Prune-SgLayoutFiles 20
            Update-SgLayoutLabel
            $g.Close()
        } catch {
            [System.Windows.Forms.MessageBox]::Show($g,('Could not arm the reference picture: '+$_.Exception.Message),'Layout editor')|Out-Null
        }
    })
    $closeBtn=New-Object System.Windows.Forms.Button; $closeBtn.Text='Close (no init image)'; $closeBtn.Location=New-Object System.Drawing.Point(592,532); $closeBtn.Size=New-Object System.Drawing.Size(180,26)
    # v0.3.46 (user): '?' manual button for the whole Layout flow.
    $layHelp=New-Object System.Windows.Forms.Button; $layHelp.Text='What is Layout? ?'; $layHelp.Location=New-Object System.Drawing.Point(592,564); $layHelp.Size=New-Object System.Drawing.Size(180,26)
    $layHelp.FlatStyle='Flat'; $layHelp.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $layHelp.ForeColor=$cText
    $layHelp.Add_Click({ Show-SgManualExplainer $g 'Layout - the short manual' (Get-SgLayoutManualText) })
    $g.Controls.Add($layHelp)
    $edTip.SetToolTip($layHelp,'NEW TO LAYOUT? Opens a manual: the whole flow, strength,'+"`r`n"+'repaint modes, Paint mask, keep-face options.'); $g.Controls.Add($closeBtn)
    $closeBtn.Add_Click({ $g.Close() })
    $xyStatus=New-Object System.Windows.Forms.Label; $xyStatus.Text=''; $xyStatus.Location=New-Object System.Drawing.Point(12,558); $xyStatus.Size=New-Object System.Drawing.Size(560,18); $xyStatus.ForeColor=$cMuted; $g.Controls.Add($xyStatus)
    # --- v0.3.46 PAINT toolbar (under the canvas) --------------------------
    # Painted masks are the most common real-world inpaint use (change only
    # the hair / remove an object / swap an outfit) - a rect mask cannot
    # isolate hair around a face. White strokes on the mask bitmap mark the
    # repaint region; everything else stays bit-exact.
    $paintChk=New-Object System.Windows.Forms.CheckBox; $paintChk.Text='Paint mask'; $paintChk.Location=New-Object System.Drawing.Point(12,580); $paintChk.Size=New-Object System.Drawing.Size(100,22); $paintChk.ForeColor=$cText; $g.Controls.Add($paintChk)
    $brushLbl=New-Object System.Windows.Forms.Label; $brushLbl.Text='Brush'; $brushLbl.Location=New-Object System.Drawing.Point(114,583); $brushLbl.Size=New-Object System.Drawing.Size(36,18); $brushLbl.ForeColor=$cMuted; $g.Controls.Add($brushLbl)
    $brushNum=New-Object System.Windows.Forms.NumericUpDown; $brushNum.Minimum=4; $brushNum.Maximum=200; $brushNum.Value=28; $brushNum.Location=New-Object System.Drawing.Point(150,580); $brushNum.Size=New-Object System.Drawing.Size(48,23); $brushNum.BackColor=$cPanel; $brushNum.ForeColor=$cText; $g.Controls.Add($brushNum)
    $eraseChk=New-Object System.Windows.Forms.CheckBox; $eraseChk.Text='Erase'; $eraseChk.Location=New-Object System.Drawing.Point(200,580); $eraseChk.Size=New-Object System.Drawing.Size(56,22); $eraseChk.ForeColor=$cText; $g.Controls.Add($eraseChk)
    $fillChk=New-Object System.Windows.Forms.CheckBox; $fillChk.Text='Fill'; $fillChk.Location=New-Object System.Drawing.Point(258,580); $fillChk.Size=New-Object System.Drawing.Size(42,22); $fillChk.ForeColor=$cText; $g.Controls.Add($fillChk)
    # v0.3.46 (bench todo): the flood tolerance was hardcoded 32 per channel
    # - loose photos needed a tighter grab, flat-color posters a looser one.
    # 'Tol' = max per-channel color distance a pixel may differ from the
    # clicked pixel and still join the fill.
    $tolLbl=New-Object System.Windows.Forms.Label; $tolLbl.Text='Tol'; $tolLbl.Location=New-Object System.Drawing.Point(302,583); $tolLbl.Size=New-Object System.Drawing.Size(24,18); $tolLbl.ForeColor=$cMuted; $g.Controls.Add($tolLbl)
    $tolNum=New-Object System.Windows.Forms.NumericUpDown; $tolNum.Minimum=0; $tolNum.Maximum=100; $tolNum.Value=32; $tolNum.Location=New-Object System.Drawing.Point(326,580); $tolNum.Size=New-Object System.Drawing.Size(44,23); $tolNum.BackColor=$cPanel; $tolNum.ForeColor=$cText; $g.Controls.Add($tolNum)
    $growBtn=New-Object System.Windows.Forms.Button; $growBtn.Text='Grow'; $growBtn.Location=New-Object System.Drawing.Point(372,580); $growBtn.Size=New-Object System.Drawing.Size(42,24); $growBtn.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $growBtn.ForeColor=$cText; $growBtn.FlatStyle='Flat'; $g.Controls.Add($growBtn)
    $erodeBtn=New-Object System.Windows.Forms.Button; $erodeBtn.Text='Shrink'; $erodeBtn.Location=New-Object System.Drawing.Point(416,580); $erodeBtn.Size=New-Object System.Drawing.Size(46,24); $erodeBtn.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $erodeBtn.ForeColor=$cText; $erodeBtn.FlatStyle='Flat'; $g.Controls.Add($erodeBtn)
    $clearPaintBtn=New-Object System.Windows.Forms.Button; $clearPaintBtn.Text='Clear'; $clearPaintBtn.Location=New-Object System.Drawing.Point(464,580); $clearPaintBtn.Size=New-Object System.Drawing.Size(44,24); $clearPaintBtn.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $clearPaintBtn.ForeColor=$cText; $clearPaintBtn.FlatStyle='Flat'; $g.Controls.Add($clearPaintBtn)
    # v0.3.46 (user: 'audit all boxes and options... i want everything
    # explained'): every remaining editor control got a hover hint.
    $edTip.SetToolTip($clearPaintBtn,'Erase the whole painted mask in one click (Undo takes it back).')
    $edTip.SetToolTip($appBtn,'Apply the typed X / Y / W / H values to the subject placement on the canvas.')
    $edTip.SetToolTip($xBox,'Subject left edge, in canvas pixels.')
    $edTip.SetToolTip($yBox,'Subject top edge, in canvas pixels.')
    $edTip.SetToolTip($swBox,'Subject width, in canvas pixels.')
    $edTip.SetToolTip($shBox,'Subject height, in canvas pixels.')
    $edTip.SetToolTip($presCombo,'Canvas preset: sets the composed image size in pixels.')
    $edTip.SetToolTip($sizeBtn,'Apply the typed canvas width x height (pixels).')
    $edTip.SetToolTip($bgBtn,'Pick a background photo for the canvas.')
    $edTip.SetToolTip($bgColorBtn,'Fill the canvas with a solid color instead of a photo.')
    $edTip.SetToolTip($subBtn,'Load a subject picture onto the canvas (PNG with transparency works best).')
    $edTip.SetToolTip($subSelBtn,'Place the picture selected in the left file list as the subject.')
    $edTip.SetToolTip($subFullBtn,'Stretch the subject to fill the whole canvas.')
    $edTip.SetToolTip($modeAll,'One full-scene render: the engine repaints EVERYTHING from your prompt (recommended).')
    $edTip.SetToolTip($modeSub,'Only the subject area is repainted by the prompt; the background stays pixel-exact.')
    $edTip.SetToolTip($modeBg,'Only the scene around the subject is repainted; the subject stays pixel-exact.')
    $edTip.SetToolTip($useBtn,'Send the composed canvas to the main window as the init image'+"`r`n"+'the engine repaints (img2img).')
    $edTip.SetToolTip($refBtn,'Pass the composed canvas (or the selected picture) as a REFERENCE for editing.'+"`r`n"+'No strength or mask: write what should change in the prompt; the face, identity'+"`r`n"+'and framing are kept. Full-size references are slower but keep identity best.')
    $edTip.SetToolTip($refDraftChk,'Downscale the reference to 512 px (long edge) before editing:'+"`r`n"+'about twice as fast, but framing and background can drift more.'+"`r`n"+'Leave unchecked for the most faithful edit.')
    $undoBtn=New-Object System.Windows.Forms.Button; $undoBtn.Text='Undo'; $undoBtn.Location=New-Object System.Drawing.Point(510,580); $undoBtn.Size=New-Object System.Drawing.Size(46,24); $undoBtn.BackColor=[System.Drawing.Color]::FromArgb(38,48,65); $undoBtn.ForeColor=$cText; $undoBtn.FlatStyle='Flat'; $g.Controls.Add($undoBtn)
    $edTip.SetToolTip($growBtn,'Grow the whole painted mask outwards (a quarter of the brush size)'+"`r`n"+'- swallows stray hair strands around the marked area in one click.')
    $edTip.SetToolTip($erodeBtn,'Shrink the whole painted mask inwards (a quarter of the brush size)'+"`r`n"+'- pulls the mask back off the face after growing it.')
    $edTip.SetToolTip($paintChk,'Mark what the engine may repaint: drag on the canvas. The prompt changes'+"`r`n"+'ONLY the painted pixels; the rest stays pixel-exact.')
    $edTip.SetToolTip($eraseChk,'Drag to erase painted marks. Check together with FILL to flood-erase:'+"`r`n"+'one click un-fills a whole leaked region.')
    $edTip.SetToolTip($fillChk,'Click a region: the whole connected area of similar color is masked -'+"`r`n"+'the fast way to cover hair. The mask edge grows by a quarter of the brush size.'+"`r`n"+'Fix leaks with Erase. Needs ''Paint mask'' checked.')
    $edTip.SetToolTip($tolNum,'Fill tolerance: how different a pixel may be from'+"`r`n"+'the clicked color and still join the fill. 32 default;'+"`r`n"+'lower = tighter grab on photos, higher = looser.')
    $edTip.SetToolTip($undoBtn,'One step back: undoes the last paint stroke, fill click,'+"`r`n"+'grow/shrink or clear (up to 15 steps).')
    $edTip.SetToolTip($brushNum,'Brush diameter in canvas pixels.')
    $clearPaintBtn.Add_Click({ Push-SgUndo; New-SgPaintBmp; Update-SgPreview })
    $growBtn.Add_Click({
        if(-not $L.PaintBmp){ New-SgPaintBmp }
        Push-SgUndo
        $growR=[Math]::Max(2,[int][Math]::Round($brushNum.Value/4.0))
        [SgPaint.Tools]::Dilate($L.PaintBmp,$growR)
        $xyStatus.Text=('Mask grown by {0} px - Undo takes it back' -f $growR)
        Update-SgPreview
    })
    $erodeBtn.Add_Click({
        if(-not $L.PaintBmp){ return }
        Push-SgUndo
        $eroR=[Math]::Max(2,[int][Math]::Round($brushNum.Value/4.0))
        [SgPaint.Tools]::Erode($L.PaintBmp,$eroR)
        $xyStatus.Text=('Mask shrunk by {0} px - Undo takes it back' -f $eroR)
        Update-SgPreview
    })
    $undoBtn.Add_Click({
        if(Pop-SgUndo){
            $L.HasPaint=Test-SgPaintHasWhite
            Update-SgPreview
        } else { $xyStatus.Text='Nothing to step back to.' }
    })
    $paintChk.Add_CheckedChanged({
        $L.PaintMode=$paintChk.Checked
        if($paintChk.Checked){
            if(-not ($L.BgImage -or $L.Subject)){
                $paintChk.Checked=$false; $L.PaintMode=$false
                [void][System.Windows.Forms.MessageBox]::Show($g,'Import a background or a subject first - the paint marks which part of THAT picture to repaint.','Layout editor')
                return
            }
            if(-not $L.PaintBmp){ New-SgPaintBmp }
            $modeAll.Enabled=$false; $modeSub.Enabled=$false; $modeBg.Enabled=$false
        } else {
            $modeAll.Enabled=$true; $modeSub.Enabled=$true; $modeBg.Enabled=$true
        }
        $L.Erase=$false; $eraseChk.Checked=$false
        Update-SgPreview
    })
    $eraseChk.Add_CheckedChanged({ $L.Erase=$eraseChk.Checked })
    # v0.3.46: Erase and Fill may BOTH be checked = FLOOD-ERASE: one click
    # on a leaked region un-fills the whole connected blob (the reverse of
    # the fill tool - no strand-by-strand brushing to clean leaks).
    $fillChk.Add_CheckedChanged({ $L.Fill=$fillChk.Checked })
    # --- drag the subject on the canvas ------------------------------------
    # v0.3.46 (user report: 'cant drag anything'): two problems fixed.
    # (1) A full-canvas subject could never MOVE (clamped to 0) - it must be
    # SHRUNK first, so resize-by-drag is added: drag the SE corner to resize
    # (aspect locked), drag inside to move. (2) The mouse mapping ignored
    # the Zoom letterboxing (black bars), which skewed Y by half the bar.
    # Get-SgCanvasPoint converts mouse coords to image coords correctly.
    # v0.3.46 zoom: the visible region of the canvas, clamped to bounds.
    function Get-SgViewRect {
        $z=[Math]::Max(1.0,[double]$L.Zoom)
        $vw=[double]$L.W/$z; $vh=[double]$L.H/$z
        $vx=[double]$L.ZoomCx-$vw/2; $vy=[double]$L.ZoomCy-$vh/2
        if($vx -lt 0){$vx=0}; if($vy -lt 0){$vy=0}
        if($vx+$vw -gt $L.W){$vx=$L.W-$vw}; if($vy+$vh -gt $L.H){$vy=$L.H-$vh}
        if($vx -lt 0){$vx=0}; if($vy -lt 0){$vy=0}
        return @($vx,$vy,$vw,$vh,$z)
    }
    function Get-SgCanvasPoint([int]$mx,[int]$my) {
        # v0.3.46 zoom: the view is a crop of the canvas (view rect from
        # Get-SgViewRect) scaled to fit the picture box - mapping accounts
        # for both the letterbox AND the zoomed view offset.
        $cw=$cvs.ClientSize.Width; $chh=$cvs.ClientSize.Height
        $vr=Get-SgViewRect
        $vw=$vr[2]; $vh=$vr[3]
        $s=[Math]::Min($cw/$vw,$chh/$vh)
        $ox=[int][Math]::Round(($cw-$vw*$s)/2.0); $oy=[int][Math]::Round(($chh-$vh*$s)/2.0)
        $ix=[int][Math]::Round(($mx-$ox)/$s+$vr[0]); $iy=[int][Math]::Round(($my-$oy)/$s+$vr[1])
        if($ix -lt 0){$ix=0}; if($iy -lt 0){$iy=0}; if($ix -gt $L.W){$ix=$L.W}; if($iy -gt $L.H){$iy=$L.H}
        return @($ix,$iy,$s)
    }
    # v0.3.46 zoom: change the zoom keeping the canvas point (px,py) under
    # the cursor stable (zoom AT THE MOUSE); clamped 1.0-8.0.
    function Set-SgZoomAt([double]$newZ,[double]$px,[double]$py) {
        $newZ=[Math]::Max(1.0,[Math]::Min(8.0,$newZ))
        $oldZ=[Math]::Max(1.0,[double]$L.Zoom)
        if($oldZ -le 1.001){ $L.ZoomCx=[double]$L.W/2.0; $L.ZoomCy=[double]$L.H/2.0 }
        $L.ZoomCx=$px+([double]$L.ZoomCx-$px)*($oldZ/$newZ)
        $L.ZoomCy=$py+([double]$L.ZoomCy-$py)*($oldZ/$newZ)
        $L.Zoom=$newZ
    }
    $L.DragMode=''
    $cvs.Add_MouseDown({
        # v0.3.46 paint: painting takes precedence over subject dragging.
        if($L.PaintMode){
            if($_.Button -ne [System.Windows.Forms.MouseButtons]::Left){ return }
            $gcpP=Get-SgCanvasPoint ([int]$_.X) ([int]$_.Y)
            if($L.Fill){
                # v0.3.46 fill: click = the connected similar-color region
                # becomes the mask (flood fill on the composite), then the
                # edge grows by a quarter of the brush size so thin strands
                # at the boundary are covered too. With Erase ALSO checked,
                # the flooded blob is UN-FILLED instead (flood-erase).
                if(-not $script:SgPaintTools){ $xyStatus.Text='Fill tool unavailable (helper compile failed)'; return }
                if(-not $L.PaintBmp){ New-SgPaintBmp }
                Push-SgUndo
                try {
                    $srcF=New-SgCompositeBmp
                    try {
                        $fx=[Math]::Min($gcpP[0],($L.W-1)); $fy=[Math]::Min($gcpP[1],($L.H-1))
                        if($L.Erase){
                            $scratch=New-Object System.Drawing.Bitmap -ArgumentList $L.W,$L.H
                            $pgS=[System.Drawing.Graphics]::FromImage($scratch)
                            try { $pgS.Clear([System.Drawing.Color]::Black) } finally { $pgS.Dispose() }
                            $cntF=[SgPaint.Tools]::FloodFill($srcF,$scratch,$fx,$fy,[int]$tolNum.Value)
                            $growR=[Math]::Max(2,[int][Math]::Round($brushNum.Value/4.0))
                            [SgPaint.Tools]::Dilate($scratch,$growR)
                            # Stamp the flooded blob as OPAQUE BLACK into the
                            # paint mask - pixel-exact C# stamp (the ColorMatrix
                            # path was unreliable: identity rows drew the whole
                            # scratch = 'inverse the whole picture'; zeroed rows
                            # silently drew nothing).
                            [SgPaint.Tools]::StampBlack($L.PaintBmp,$scratch)
                            try { $scratch.Dispose() } catch {}
                            $xyStatus.Text=('Fill-erase: {0} px un-filled - Undo takes it back' -f $cntF)
                        } else {
                            # v0.3.46 (user: 'the more times i click fill, the
                            # more times all filled grows'): flood into a CLEAN
                            # scratch and grow ONLY the new blob, then stamp it
                            # onto the mask. Dilating the whole mask on every
                            # click re-grew every previous blob each time.
                            $scratch=New-Object System.Drawing.Bitmap -ArgumentList $L.W,$L.H
                            $pgS=[System.Drawing.Graphics]::FromImage($scratch)
                            try { $pgS.Clear([System.Drawing.Color]::Black) } finally { $pgS.Dispose() }
                            $cntF=[SgPaint.Tools]::FloodFill($srcF,$scratch,$fx,$fy,[int]$tolNum.Value)
                            $growR=[Math]::Max(2,[int][Math]::Round($brushNum.Value/4.0))
                            [SgPaint.Tools]::Dilate($scratch,$growR)
                            [SgPaint.Tools]::StampWhite($L.PaintBmp,$scratch)
                            try { $scratch.Dispose() } catch {}
                            if($cntF -gt 0){ $L.HasPaint=$true }
                            $xyStatus.Text=('Fill: {0} px masked (tol {1}), new blob edge grown {2} px - existing regions untouched' -f $cntF,[int]$tolNum.Value,$growR)
                        }
                    } finally { $srcF.Dispose() }
                } catch { $xyStatus.Text=('Fill failed: '+$_.Exception.Message) }
                Update-SgPreview
                return
            }
            $L.Painting=$true; $L.LastPt=@($gcpP[0],$gcpP[1])
            Push-SgUndo
            Paint-SgStroke $gcpP[0] $gcpP[1] $gcpP[0] $gcpP[1]
            Update-SgPreview
            return
        }
        if(-not $L.Subject){ return }
        $gcp=Get-SgCanvasPoint ([int]$_.X) ([int]$_.Y)
        $pX=$gcp[0]; $pY=$gcp[1]
        if($pX -ge $L.SX -and $pX -le ($L.SX+$L.SW) -and $pY -ge $L.SY -and $pY -le ($L.SY+$L.SH)){
            # SE-corner zone (about 12 SCREEN px) = resize; anywhere else in
            # the subject = move.
            $grabZone=[int][Math]::Ceiling(20.0/[Math]::Max(0.01,[double]$gcp[2]))
            if(($L.SX+$L.SW-$pX) -le $grabZone -and ($L.SY+$L.SH-$pY) -le $grabZone){
                $L.DragMode='resize'; $cvs.Cursor='SizeNWSE'
                if($L.SW -gt 0){ $L.DragAspect=[double]$L.SH/[double]$L.SW }
            } else {
                $L.DragMode='move'
                $L.DragOff=New-Object System.Drawing.Point(($pX-$L.SX),($pY-$L.SY))
                $cvs.Cursor='SizeAll'
            }
        } else { $L.DragMode=''; $L.DragOff=[System.Drawing.Point]::Empty }
    })
    $cvs.Add_MouseMove({
        # v0.3.46 paint: stroke while the left button is held, cross cursor
        # otherwise; painting never moves/resizes the subject.
        if($L.PaintMode){
            if($_.Button -eq [System.Windows.Forms.MouseButtons]::Left -and $L.Painting){
                $gcpPm=Get-SgCanvasPoint ([int]$_.X) ([int]$_.Y)
                Paint-SgStroke $L.LastPt[0] $L.LastPt[1] $gcpPm[0] $gcpPm[1]
                $L.LastPt=@($gcpPm[0],$gcpPm[1])
                Update-SgPreview
            } else { $cvs.Cursor='Cross' }
            return
        }
        if(-not $L.Subject){ return }
        $gcpH=Get-SgCanvasPoint ([int]$_.X) ([int]$_.Y)
        $hoverGrab=[int][Math]::Ceiling(20.0/[Math]::Max(0.01,[double]$gcpH[2]))
        if($_.Button -ne [System.Windows.Forms.MouseButtons]::Left){
            # Hover cursor hints: corner = resize arrows, inside = move arrows.
            if(($L.SX+$L.SW-$gcpH[0]) -le $hoverGrab -and ($L.SY+$L.SH-$gcpH[1]) -le $hoverGrab){ $cvs.Cursor='SizeNWSE' }
            elseif($gcpH[0] -ge $L.SX -and $gcpH[0] -le ($L.SX+$L.SW) -and $gcpH[1] -ge $L.SY -and $gcpH[1] -le ($L.SY+$L.SH)){ $cvs.Cursor='SizeAll' }
            else { $cvs.Cursor='Default' }
            return
        }
        $pX=$gcpH[0]; $pY=$gcpH[1]
        if($L.DragMode -eq 'move'){
            $nx=$pX-$L.DragOff.X; $ny=$pY-$L.DragOff.Y
            if($nx -lt 0){$nx=0}; if($ny -lt 0){$ny=0}
            if($nx+$L.SW -gt $L.W){$nx=$L.W-$L.SW}; if($ny+$L.SH -gt $L.H){$ny=$L.H-$L.SH}
            if($nx -ne $L.SX -or $ny -ne $L.SY){
                $L.SX=$nx; $L.SY=$ny
                $xBox.Text=[string]$nx; $yBox.Text=[string]$ny
                Update-SgPreview
            }
        } elseif($L.DragMode -eq 'resize'){
            $nw=$pX-$L.SX; if($nw -lt 16){$nw=16}; if($nw -gt ($L.W-$L.SX)){$nw=$L.W-$L.SX}
            $nh=[int][Math]::Round($nw*$L.DragAspect)
            if($nh -lt 16){ $nh=16; $nw=[int][Math]::Round($nh/[Math]::Max(0.0001,$L.DragAspect)); if($nw -gt ($L.W-$L.SX)){$nw=$L.W-$L.SX; $nh=[int][Math]::Round($nw*$L.DragAspect)} }
            if($nh -gt ($L.H-$L.SY)){ $nh=$L.H-$L.SY; $nw=[int][Math]::Round($nh/[Math]::Max(0.0001,$L.DragAspect)); if($nw -lt 16){$nw=16; $nh=[int][Math]::Round($nw*$L.DragAspect)} }
            if($nw -ne $L.SW -or $nh -ne $L.SH){
                $L.SW=$nw; $L.SH=$nh
                $swBox.Text=[string]$nw; $shBox.Text=[string]$nh
                Update-SgPreview
            }
        }
    })
    $cvs.Add_MouseUp({ $L.Painting=$false; $L.LastPt=$null; $L.DragMode=''; $L.DragOff=[System.Drawing.Point]::Empty; $cvs.Cursor='Default' })
    # --- v0.3.46 zoom: wheel over the canvas zooms AT THE CURSOR ----------
    # WinForms sends MouseWheel to the FOCUSED control, so the canvas takes
    # focus when the mouse enters it (wheel then works on hover).
    $cvs.TabStop=$true
    $cvs.Add_MouseEnter({ try { $cvs.Focus() } catch {} })
    $cvs.Add_MouseWheel({
        # Cursor->client coords via PointToClient: MouseWheel location
        # reporting differs across controls, this is always right.
        $cpW=$cvs.PointToClient([System.Windows.Forms.Cursor]::Position)
        $gcpW=Get-SgCanvasPoint ([int]$cpW.X) ([int]$cpW.Y)
        $zoomFactor=if($_.Delta -gt 0){ 1.15 } else { 1/1.15 }
        Set-SgZoomAt ([double]$L.Zoom*$zoomFactor) ([double]$gcpW[0]) ([double]$gcpW[1])
        Update-SgPreview
    })
    if($script:SgLayoutInit -and $script:SgLayoutInit.Path){
        $prev=Get-AbsoluteAppPath ([string]$script:SgLayoutInit.Path)
        if(Test-Path -LiteralPath $prev -PathType Leaf){
            try {
                $strBox.Text=([double]$script:SgLayoutInit.Strength).ToString([System.Globalization.CultureInfo]::InvariantCulture)
                # DeepSeek audit finding 10: restore the repaint-mode radios
                # from the armed layout, so re-arming can't silently flip the
                # mode to the 'Everything' default (or to 'direct' after the
                # full-canvas re-fit).
                switch([string]$script:SgLayoutInit.MaskMode){
                    'subject' { $modeSub.Checked=$true }
                    'background' { $modeBg.Checked=$true }
                    'direct' { $modeAll.Checked=$true }
                    'painted' { $modeAll.Checked=$true }
                    default { $modeAll.Checked=$true }
                }
                Set-SgSubject ([System.Drawing.Image]::FromFile($prev))
                if(-not $L.BgImage){ $L.BgColor=[System.Drawing.Color]::FromArgb(24,29,40) }
                $L.SolidBgSaved=[bool]$script:SgLayoutInit.SolidBg
                # v0.3.46 paint: restore painted masks into the editor so
                # re-arming keeps the exact strokes instead of losing them
                # (the mask file is the authoritative stroke state).
                if([string]$script:SgLayoutInit.MaskMode -eq 'painted'){
                    try {
                        $pmAbs=Get-AbsoluteAppPath ([string]$script:SgLayoutInit.Mask)
                        if(Test-Path -LiteralPath $pmAbs -PathType Leaf){
                            $pmsR=New-Object System.IO.MemoryStream -ArgumentList (,[byte[]][System.IO.File]::ReadAllBytes($pmAbs))
                            $pimgR=[System.Drawing.Image]::FromStream($pmsR)
                            if($L.PaintBmp){ try { $L.PaintBmp.Dispose() } catch {} }
                            $L.PaintBmp=New-Object System.Drawing.Bitmap $L.W,$L.H
                            $pgR=[System.Drawing.Graphics]::FromImage($L.PaintBmp)
                            try { $pgR.Clear([System.Drawing.Color]::Black); $pgR.DrawImage($pimgR,0,0,$L.W,$L.H) } finally { $pgR.Dispose() }
                            $pimgR.Dispose(); $pmsR.Dispose()
                            $L.HasPaint=$true
                            $paintChk.Checked=$true
                            # v0.3.46 (bench todo): seed the undo stack with the
                            # freshly loaded mask so the FIRST paint operation
                            # after a re-arm can be undone back to the armed
                            # state (a fresh editor otherwise starts empty and
                            # the first Undo has nothing to pop).
                            Push-SgUndo
                        }
                    } catch {}
                }
            } catch {}
        }
    }
    Update-SgPreview
    try {
        $wa=[System.Windows.Forms.Screen]::FromControl($g).WorkingArea
        if($g.Height -gt $wa.Height-40){ $g.Height=$wa.Height-40; $cvs.Height=$g.ClientSize.Height-96; $xyStatus.Location=New-Object System.Drawing.Point(12,($g.ClientSize.Height-30))
            # Qwen audit finding 5: keep the commit buttons on-screen too -
            # the shrink used to cut 'Use as init image' and hide 'Close'.
            try { $useBtn.Top=$g.ClientSize.Height-96; $refBtn.Top=$g.ClientSize.Height-96; $closeBtn.Top=$g.ClientSize.Height-60 } catch {}
            # v0.3.46 fix (user: 'clear paint button is under a box'): the
            # paint toolbar row stayed at its designed y while the canvas
            # grew with the shrink and covered it. The canvas now keeps
            # 36 px more room and the whole toolbar row follows the shrink.
            try {
                $paintRowTop=$g.ClientSize.Height-82
                foreach($pctl in @($paintChk,$brushLbl,$brushNum,$eraseChk,$fillChk,$tolLbl,$tolNum,$growBtn,$erodeBtn,$clearPaintBtn,$undoBtn)){ $pctl.Top=$paintRowTop }
            } catch {}
        }
    } catch {}
    $g.Add_FormClosed({ try { if($L.Subject){$L.Subject.Dispose(); $L.Subject=$null} } catch {}; try { if($L.BgImage){$L.BgImage.Dispose(); $L.BgImage=$null} } catch {}; try { if($L.PaintBmp){$L.PaintBmp.Dispose(); $L.PaintBmp=$null} } catch {}; foreach($snapU in $L.Undo){ if($snapU){ try { $snapU.Dispose() } catch {} } }; $L.Undo.Clear() })
    $g.ShowDialog($Owner) | Out-Null
    $g.Dispose()
}
# Main-panel layout state + label; Update-SgLayoutLabel is defined in the
# main panel scope where the label controls exist.
$script:SgLayoutInit=$null
function Show-SgEngineBackupRestore([System.Windows.Forms.Form]$Owner,[string]$enginePath,[string]$engineBin,[System.Collections.ArrayList]$log,[string]$stamp) {
    # Manual rollback: lists the automatic engine-backup-<time> folders the
    # updater created next to the engine folder and copies a chosen one back.
    # Backups contain only the engine files (exe + DLLs) - the large model
    # files in the models folder are never backed up or modified by an engine
    # update, so they need no backup and are never touched by a rollback.
    $backupParent=[System.IO.Path]::GetDirectoryName($engineBin)
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    # Backups are compressed zip archives (engine-backup-<time>.zip); older
    # uncompressed engine-backup-<time> folders from previous versions are
    # still listed and restorable.
    $backups=@()
    try {
        $backups+=@(Get-ChildItem -LiteralPath $backupParent -File -Filter 'engine-backup-*.zip' -ErrorAction SilentlyContinue | ForEach-Object {
            $cnt=0; $bytes=0
            try { $ar=[System.IO.Compression.ZipFile]::OpenRead($_.FullName); try { $cnt=@($ar.Entries).Count; foreach($e2 in $ar.Entries){ $bytes+=$e2.Length } } finally { $ar.Dispose() } } catch {}
            @{ Path=$_.FullName; Kind='zip'; Name=$_.Name; Count=$cnt; Bytes=$bytes }
        })
        $backups+=@(Get-ChildItem -LiteralPath $backupParent -Directory -Filter 'engine-backup-*' -ErrorAction SilentlyContinue | ForEach-Object {
            $bf=@(Get-ChildItem -LiteralPath $_.FullName -File -ErrorAction SilentlyContinue); $sz=0; foreach($f in $bf){ $sz+=$f.Length }
            @{ Path=$_.FullName; Kind='folder'; Name=$_.Name; Count=$bf.Count; Bytes=$sz }
        })
    } catch {}
    $backups=@($backups | Sort-Object -Property Name -Descending)
    if($backups.Count -eq 0){
        [System.Windows.Forms.MessageBox]::Show($Owner,("No engine backups were found next to:`r`n{0}`r`n`r`nA compressed backup archive is created automatically every time the engine is updated. Backups only contain the engine files - the large model files are never modified by an engine update, so they need no backup." -f $backupParent),'Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        return
    }
    $d=New-Object System.Windows.Forms.Form
    $d.Text='Restore engine backup (roll back)'
    $d.Size=New-Object System.Drawing.Size(640,400); $d.StartPosition='CenterParent'; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false
    $d.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $d.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $d.Font=New-Object System.Drawing.Font('Segoe UI',9)
    $cText=[System.Drawing.Color]::FromArgb(230,236,245); $cMuted=[System.Drawing.Color]::FromArgb(145,161,185)
    $info=New-Object System.Windows.Forms.Label; $info.Text='Automatic backups made before each engine update. Restoring copies the backup files back over the current ones; the engine must not be running.'; $info.Location=New-Object System.Drawing.Point(12,12); $info.Size=New-Object System.Drawing.Size(600,34); $info.ForeColor=$cMuted; $d.Controls.Add($info)
    $lb=New-Object System.Windows.Forms.ListBox; $lb.Location=New-Object System.Drawing.Point(12,52); $lb.Size=New-Object System.Drawing.Size(600,180); $lb.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $lb.ForeColor=$cText; $lb.BorderStyle='FixedSingle'; $d.Controls.Add($lb)
    foreach($b in $backups){
        $bTag=''
        if([string]$b.Name -like 'engine-backup-cudart-*'){ $bTag=' [CUDA runtime]' }
        elseif([string]$b.Name -match '^engine-backup-(cpu|vulkan)-'){ $bTag=' [side-by-side engine copy]' }
        [void]$lb.Items.Add(($b.Name+'   ('+$b.Count+' files, '+[math]::Round($b.Bytes/1MB)+' MB'+$(if($b.Kind -eq 'zip'){', compressed'}else{''})+')'+$bTag))
    }
    if($lb.Items.Count -gt 0){ $lb.SelectedIndex=0 }
    $status=New-Object System.Windows.Forms.Label; $status.Location=New-Object System.Drawing.Point(12,244); $status.Size=New-Object System.Drawing.Size(600,44); $status.ForeColor=$cMuted; $d.Controls.Add($status)
    $restoreBtn=New-Object System.Windows.Forms.Button; $restoreBtn.Text='Restore this backup...'; $restoreBtn.Location=New-Object System.Drawing.Point(12,296); $restoreBtn.Size=New-Object System.Drawing.Size(170,32); $restoreBtn.FlatStyle='Flat'; $restoreBtn.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $restoreBtn.ForeColor=[System.Drawing.Color]::White; $d.Controls.Add($restoreBtn)
    $cancelBtn=New-Object System.Windows.Forms.Button; $cancelBtn.Text='Cancel'; $cancelBtn.Location=New-Object System.Drawing.Point(510,296); $cancelBtn.Size=New-Object System.Drawing.Size(90,32)
    # v0.3.46 tooltip audit: backup list + restore.
    $bkTip=New-Object System.Windows.Forms.ToolTip; $bkTip.AutoPopDelay=300000; $bkTip.InitialDelay=300; Add-SgTipDispose $bkTip $lb
    $bkTip.SetToolTip($lb,'Automatic backups made before engine updates (newest first).')
    $bkTip.SetToolTip($restoreBtn,'Copy the selected backup back into place. The current files are'+"`r`n"+'kept as .old-<time> first, so this is reversible.'); $cancelBtn.FlatStyle='Flat'; $cancelBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $cancelBtn.ForeColor=$cText; $d.Controls.Add($cancelBtn)
    $cancelBtn.Add_Click({$d.Close()})
    $restoreBtn.Add_Click({
        if($lb.SelectedIndex -lt 0){ [System.Windows.Forms.MessageBox]::Show($d,'Select a backup first.','Restore engine backup')|Out-Null; return }
        $b=$backups[$lb.SelectedIndex]
        # v0.3.56: variant-specific backups belong back into that variant's
        # own folder. Never copy a CPU backup into the active Vulkan folder.
        $restoreTarget=$engineBin
        if([string]$b.Name -match '^engine-backup-(cpu|vulkan)-'){
            $variantKey2=$Matches[1]
            $engineParent2=[System.IO.Path]::GetDirectoryName($engineBin)
            $engineRoot2=if([System.IO.Path]::GetFileName($engineParent2).TrimEnd('') -ieq 'engines'){ $engineParent2 } else { Join-Path $engineParent2 'engines' }
            $restoreTarget=Join-Path $engineRoot2 $variantKey2
        }
        $bf=@()
        if($b.Kind -eq 'zip'){
            try { $ar=[System.IO.Compression.ZipFile]::OpenRead($b.Path); try { $bf=@($ar.Entries | ForEach-Object { @{ Name=[System.IO.Path]::GetFileName($_.FullName); Length=$_.Length } }) } finally { $ar.Dispose() } } catch { $bf=@() }
        } else {
            $bf=@(Get-ChildItem -LiteralPath $b.Path -File -ErrorAction SilentlyContinue | ForEach-Object { @{ Name=$_.Name; Length=$_.Length; FullName=$_.FullName } })
        }
        if($bf.Count -eq 0){ [System.Windows.Forms.MessageBox]::Show($d,'That backup is empty or unreadable.','Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null; return }
        $busy=@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue)
        if($busy.Count -gt 0){ [System.Windows.Forms.MessageBox]::Show($d,'sd-cli or sd-server is currently running. Wait for it to finish and try again.','Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null; return }
        $sz=0; foreach($f in $bf){ $sz+=$f.Length }
        $answer=[System.Windows.Forms.MessageBox]::Show($d,("Roll back the engine to this backup?`r`n`r`nBackup: {0}`r`nFiles copied into: {1}`r`nContents: {2} files ({3} MB)`r`n`r`nThe current engine files are overwritten by the backup contents. Models, prompts, outputs and settings are never touched.`r`n`r`nRestore now?" -f $b.Name,$restoreTarget,$bf.Count,[math]::Round($sz/1MB)),'Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
        if($answer -ne [System.Windows.Forms.DialogResult]::Yes){ return }
        $restoreStage=''
        try {
            $d.Cursor='WaitCursor'; $restoreBtn.Enabled=$false; $cancelBtn.Enabled=$false
            $status.Text='Restoring the backup files...'
            [System.Windows.Forms.Application]::DoEvents()
            if($b.Kind -eq 'zip'){
                $restoreStage=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Backup-Restore-'+[guid]::NewGuid().ToString('N'))
                [System.IO.Compression.ZipFile]::ExtractToDirectory($b.Path,$restoreStage)
                New-Item -ItemType Directory -Path $restoreTarget -Force | Out-Null
                foreach($f in (Get-ChildItem -LiteralPath $restoreStage -File)){ Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $restoreTarget $f.Name) -Force; [void]$log.Add(('Restored '+$f.Name+' from '+$b.Name+' into '+$restoreTarget+' (compressed backup)')) }
            } else {
                New-Item -ItemType Directory -Path $restoreTarget -Force | Out-Null
                foreach($f in $bf){ Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $restoreTarget $f.Name) -Force; [void]$log.Add(('Restored '+$f.Name+' from '+$b.Name+' into '+$restoreTarget)) }
            }
            $restoreExe=Join-Path $restoreTarget 'sd-cli.exe'
            $out=Get-SgEngineVersionOutput $restoreExe
            if([string]::IsNullOrWhiteSpace($out)){
                [void]$log.Add(('WARNING: rollback from '+$b.Name+' did not produce a working engine version output'))
                $status.Text='Backup restored, but sd-cli.exe does not report a version.'
                [System.Windows.Forms.MessageBox]::Show($d,("The backup files were copied, but sd-cli.exe does not report a version.`r`nIf the engine does not start, the backup itself may be incomplete - copy files manually from:`r`n{0}" -f $b.Path),'Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            } else {
                [void]$log.Add(('Rollback from '+$b.Name+' verified, engine reports: '+$out))
                $status.Text=('Rollback complete. Engine now: '+$out)
                [System.Windows.Forms.MessageBox]::Show($d,("Rollback complete - the engine files from {0} were restored and the engine was verified working.`r`n`r`nEngine reports: {1}" -f $b.Name,$out),'Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            }
        } catch {
            [void]$log.Add(('ERROR during backup restore: '+$_.Exception.Message))
            $status.Text=('Restore failed: '+$_.Exception.Message)
            [System.Windows.Forms.MessageBox]::Show($d,("The restore failed: {0}`r`nCopy the files manually from the backup folder if needed.`r`n`r`nDetails: logs\engine-update-{1}.txt" -f $_.Exception.Message,$stamp),'Restore engine backup',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
        } finally {
            $d.Cursor='Default'; $restoreBtn.Enabled=$true; $cancelBtn.Enabled=$true
            if($restoreStage -and (Test-Path -LiteralPath $restoreStage)){ Remove-Item -LiteralPath $restoreStage -Recurse -Force -ErrorAction SilentlyContinue }
            try { $logDir=Join-Path $script:AppRoot 'logs'; if(-not(Test-Path -LiteralPath $logDir)){New-Item -ItemType Directory -Path $logDir -Force|Out-Null}; ($log -join "`r`n") | Set-Content -LiteralPath (Join-Path $logDir ('engine-update-'+$stamp+'.txt')) -Encoding UTF8 } catch {}
        }
    })
    [void]$d.ShowDialog($Owner)
    $d.Dispose()
}
function Test-SgModelTargetName([string]$LocalPath,[string]$ExpectedName) {
    if([string]::IsNullOrWhiteSpace($LocalPath) -or [string]::IsNullOrWhiteSpace($ExpectedName)){ return $false }
    return ([System.IO.Path]::GetFileName($LocalPath).Equals($ExpectedName,[System.StringComparison]::OrdinalIgnoreCase))
}
function Test-SgModelSourceIdentity([string]$LocalPath,[string]$ExpectedName,[int64]$ExpectedSize) {
    if(-not (Test-SgModelTargetName $LocalPath $ExpectedName)){ return $false }
    if(-not (Test-Path -LiteralPath $LocalPath -PathType Leaf)){ return $false }
    if($ExpectedSize -le 0){ return $true }
    return ((Get-Item -LiteralPath $LocalPath).Length -eq $ExpectedSize)
}
function Get-SgModelBackupPath([string]$LocalPath,[string]$Stamp) {
    if([string]::IsNullOrWhiteSpace($LocalPath) -or [string]::IsNullOrWhiteSpace($Stamp)){ return '' }
    $destDir=[System.IO.Path]::GetDirectoryName($LocalPath)
    $oldName=([System.IO.Path]::GetFileNameWithoutExtension($LocalPath))+'.old-'+$Stamp+([System.IO.Path]::GetExtension($LocalPath))
    return (Join-Path $destDir $oldName)
}
function Get-SgModelUpdateInfo {
    # Checks the known model sources on Hugging Face against the local files:
    # remote LFS size vs local file size (metadata only - no multi-GB
    # downloads). Sizes of multi-GB LFS files are a reliable version signal.
    # v0.3.4: $Variant selects the PRECISION variant of the diffusion model and
    # the text encoder LLM - 'quantized' (int8 + Q4 GGUF, the default),
    # 'q8' (near-lossless 8-bit LLM) or 'bf16' (full 16-bit, best quality).
    param([string]$Variant = 'quantized')
    $diffusion = @{ Name='moss_image_sft_int8_convrot.safetensors'; Setting='DiffusionModelPath'; Repo='Comfy-Org/MOSS-Image'; RepoPath='diffusion_models/moss_image_sft_int8_convrot.safetensors' }
    $llm = @{ Name='Qwen3.5-9B-Q4_K_M.gguf'; Setting='LlmPath'; Repo='unsloth/Qwen3.5-9B-GGUF'; RepoPath='Qwen3.5-9B-Q4_K_M.gguf' }
    if($Variant -eq 'q8'){
        $llm = @{ Name='Qwen3.5-9B-Q8_0.gguf'; Setting='LlmPath'; Repo='unsloth/Qwen3.5-9B-GGUF'; RepoPath='Qwen3.5-9B-Q8_0.gguf' }
    } elseif($Variant -eq 'bf16'){
        $diffusion = @{ Name='moss_image_sft_bf16.safetensors'; Setting='DiffusionModelPath'; Repo='Comfy-Org/MOSS-Image'; RepoPath='diffusion_models/moss_image_sft_bf16.safetensors' }
        $llm = @{ Name='Qwen3.5-9B-BF16.gguf'; Setting='LlmPath'; Repo='unsloth/Qwen3.5-9B-GGUF'; RepoPath='Qwen3.5-9B-BF16.gguf' }
    }
    $known=@(
        $diffusion,
        @{ Name='flux2-vae.safetensors'; Setting='VaePath'; Repo='Comfy-Org/MOSS-Image'; RepoPath='vae/flux2-vae.safetensors' },
        $llm,
        @{ Name='tokenizer_qwen3.5.json'; Setting='TokenizerPath'; Repo='OpenMOSS-Team/MOSS-Image-Base'; RepoPath='tokenizer/tokenizer.json' }
    )
    $out=@()
    $treeCache=@{}
    foreach($m in $known){
        $localPath=''
        if($script:Settings.Contains($m.Setting)){
            $candidate=Get-AbsoluteAppPath ([string]$script:Settings[$m.Setting])
            if($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf) -and (Test-SgModelTargetName $candidate $m.Name)){ $localPath=$candidate }
        }
        if(-not $localPath){
            $modelsDir=Join-Path $script:AppRoot 'models'
            $p=Join-Path $modelsDir $m.Name
            if(Test-Path -LiteralPath $p -PathType Leaf){ $localPath=$p }
        }
        $info=@{ Name=$m.Name; Setting=$m.Setting; Repo=$m.Repo; RepoPath=$m.RepoPath; RemoteUrl=('https://huggingface.co/'+$m.Repo+'/resolve/main/'+$m.RepoPath); LocalPath=$localPath; LocalSize=0; RemoteSize=0; RemoteDate=''; Status='check failed' }
        if($localPath){ $info.LocalSize=(Get-Item -LiteralPath $localPath).Length }
        try {
            if(-not $treeCache.ContainsKey($m.Repo)){
                $treeRaw=Invoke-RestMethod -Uri ('https://huggingface.co/api/models/'+$m.Repo+'/tree/main?recursive=true') -Headers @{Accept='application/json';'User-Agent'='Sootglass-Studio'} -TimeoutSec 20
                $tree=@($treeRaw)
                # PS 5.1 can deliver the JSON array as one nested array object
                # (nondeterministic, seen live); unwrap it so matching works.
                if($tree.Count -ge 1 -and $tree[0] -isnot [pscustomobject] -and $tree[0] -is [System.Collections.IEnumerable]){
                    $tree=@($tree[0] | ForEach-Object { $_ })
                }
                $treeCache[$m.Repo]=$tree
            }
            # Match by the exact repository path (the local file name may
            # differ from the remote one, e.g. tokenizer.json is saved as
            # tokenizer_qwen3.5.json).
            $hit=@($treeCache[$m.Repo] | Where-Object { [string]$_.path -eq $m.RepoPath } | Select-Object -First 1)
            if(-not $hit){ $info.Status='no matching file at the source'; $out+=$info; continue }
            $rs=$hit.size; if($hit.lfs -and $hit.lfs.size){ $rs=$hit.lfs.size }
            $info.RemoteSize=$rs
            $info.RemoteDate=[string]$hit.lastCommit.date
            $sourceName=[System.IO.Path]::GetFileName([string]$m.RepoPath)
            $info.SourceName=$sourceName
            # Missing files keep the 'not installed' status; the remote size
            # above lets the startup offer and the update dialog show how
            # much a fresh download needs.
            if(-not $localPath){ $info.Status='not installed' }
            elseif($rs -gt 0 -and $rs -eq $info.LocalSize){ $info.Status='up to date' } else { $info.Status='update available' }
        } catch { $info.Status='check failed' }
        $out+=$info
    }
    return $out
}
function Get-SgProbeSpeed([int64]$TotalBytes, [double]$ElapsedSec, [int64]$RampBytes, [double]$RampSec) {
    # Speed for the download probe, in MB/s (0 when not measurable).
    # The first RampBytes (TCP slow start / TLS handshake ramp-up) are
    # EXCLUDED from the timing: they measure connection setup, not the
    # steady-state speed a multi-GB model download would run at.
    if ($TotalBytes -lt 1MB) { return 0 }
    $dataBytes = $TotalBytes - $RampBytes
    $dataSec = $ElapsedSec - $RampSec
    if ($dataBytes -ge 1MB -and $dataSec -gt 0.05) { return ($dataBytes / 1MB) / $dataSec }
    # Too little data past the ramp: fall back to the full average rather
    # than answering 0 (a rough number beats none).
    if ($ElapsedSec -gt 0.05) { return ($TotalBytes / 1MB) / $ElapsedSec }
    return 0
}

function Measure-SgDownloadSpeed([string]$url) {
    # Downloads up to 2 MB of the file with a HARD 5-second wall budget and
    # returns the steady-state speed in MB/s (0 when it cannot be measured)
    # - used for the download-time estimate. Timeouts are deliberately
    # short: the probe must NEVER make the user wait - 2.5 s to connect, 5 s
    # per stalled read, 5 s total read budget (previous version waited up
    # to 20+ seconds, which the user rightly found too long; the connect
    # timeout came down from 8 s to 4 s and then to 2.5 s in v0.2.3, and the
    # sample shrank from 6 MB to 2 MB - the speed math needs 1 MB past the
    # 512 KB ramp, so 2 MB is enough).
    # An unreachable server is the NORMAL case on a machine that is offline
    # or behind a blocking proxy: it must cost ~2.5 s, not 20.
    try {
        $req=[System.Net.HttpWebRequest]::Create($url)
        $req.Method='GET'; $req.AddRange(0,2097151); $req.Timeout=2500; $req.ReadWriteTimeout=5000; $req.UserAgent='Sootglass-Studio'
        $resp=$req.GetResponse()
        try {
            $sw=[System.Diagnostics.Stopwatch]::StartNew()
            $stream=$resp.GetResponseStream()
            $buf=New-Object byte[] (256KB)
            $total=0; $rampSec=-1.0; $rampBytes=512KB
            while($true){
                $r=$stream.Read($buf,0,$buf.Length)
                if($r -le 0){ break }
                $total+=$r
                if($rampSec -lt 0 -and $total -ge $rampBytes){ $rampSec=$sw.Elapsed.TotalSeconds }
                if($total -ge 2MB){ break }
                if($sw.Elapsed.TotalSeconds -ge 5.0){ break }
            }
            $sw.Stop()
            $elapsed=$sw.Elapsed.TotalSeconds
            if($rampSec -lt 0){ $rampSec=$elapsed; $rampData=0 } else { $rampData=$rampBytes }
            return Get-SgProbeSpeed $total $elapsed $rampData $rampSec
        } finally { $resp.Close() }
    } catch {}
    return 0
}

function Get-SgDownloadSpeedFile { return (Join-Path $script:AppRoot 'config\downloadspeed.json') }
function Save-SgRealDownloadSpeed([double]$MBps, [int64]$Bytes) {
    # Records the REAL average speed of a completed model download
    # (bytes transferred / wall time) - the most honest speed signal this
    # machine has. Speeds <= 0 are ignored. Last 3 entries kept.
    if ($MBps -le 0 -or $MBps -gt 2000) { return }
    try {
        $list = New-Object System.Collections.ArrayList
        $f = Get-SgDownloadSpeedFile
        if (Test-Path -LiteralPath $f) {
            try { $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json; foreach ($e in @($data)) { [void]$list.Add($e) } } catch {}
        }
        [void]$list.Add([ordered]@{ Date = (Get-Date).ToString('o'); MBps = [Math]::Round([double]$MBps, 2); Bytes = [int64]$Bytes })
        while ($list.Count -gt 3) { $list.RemoveAt(0) }
        $dir = Join-Path $script:AppRoot 'config'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $list | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $f -Encoding UTF8
    } catch {}
}
function Load-SgRealDownloadSpeed {
    # The most recent REAL model-download speed (MB/s), or $null. Entries
    # are appended chronologically, so the LAST valid entry is the newest
    # (date strings tie when downloads complete within the same second -
    # comparing dates would then keep an older one).
    try {
        $f = Get-SgDownloadSpeedFile
        if (-not (Test-Path -LiteralPath $f)) { return $null }
        $data = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        $best = $null
        foreach ($e in @($data)) { if ([double]$e.MBps -gt 0) { $best = $e } }
        if ($best) { return [pscustomobject]@{ MBps = [double]$best.MBps; Date = [string]$best.Date; Bytes = [int64]$best.Bytes } }
    } catch {}
    return $null
}
function Get-SgCachedDownloadSpeed([int]$MaxAgeDays = 7) {
    # The last MEASURED download speed, taken from the CACHE ONLY - this
    # function never touches the network.
    # v0.2.3: measuring the speed means downloading 6 MB from the model
    # server. That is only worth doing when a download is really about to
    # start. Everywhere else (startup, opening a dialog) Sootglass uses this
    # cached number and says 'depends on your connection' when there is none.
    try {
        $real = Load-SgRealDownloadSpeed
        if ($real) {
            try { if (((Get-Date) - [datetime]$real.Date) -le [TimeSpan]::FromDays($MaxAgeDays)) { return [double]$real.MBps } } catch {}
        }
    } catch {}
    return 0
}
function Get-SgDownloadSpeedEstimate([string]$url, [int]$MaxAgeDays = 7) {
    # The best available download speed (MB/s, 0 when unknown):
    # 1. A REAL completed model download from the last $MaxAgeDays days is
    #    used ALONE - no probe, the dialog opens instantly.
    # 2. Otherwise a fresh 5-second probe is run and BLENDED 50/50 with any
    #    older real measurement (the probe sees today's network, the real
    #    number shows what a full multi-GB transfer settles at).
    $real = Load-SgRealDownloadSpeed
    $maxAge = [TimeSpan]::FromDays($MaxAgeDays)
    if ($real) {
        try { if (((Get-Date) - [datetime]$real.Date) -le $maxAge) { return [double]$real.MBps } } catch {}
    }
    $probe = Measure-SgDownloadSpeed $url
    if ($probe -gt 0 -and $real -and [double]$real.MBps -gt 0) { return [Math]::Round((($probe + [double]$real.MBps) / 2.0), 2) }
    if ($probe -gt 0) { return $probe }
    if ($real -and [double]$real.MBps -gt 0) { return [double]$real.MBps }
    return 0
}
function Find-SgRelocationDrive([int64]$needBytes) {
    # Returns the fixed local drive (other than Sootglass's current one) with the
    # most free space, if it can hold the downloads plus a healthy margin.
    try {
        $currentRoot=[System.IO.Path]::GetPathRoot((Get-AbsoluteAppPath '.')).ToUpperInvariant()
        $best=$null
        foreach($d in (Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3')){
            $root=([string]$d.DeviceID+'\').ToUpperInvariant()
            if($root -eq $currentRoot){ continue }
            if([int64]$d.FreeSpace -gt $needBytes -and ($null -eq $best -or [int64]$d.FreeSpace -gt [int64]$best.Free)){ $best=@{ Root=$root; Free=[int64]$d.FreeSpace } }
        }
        return $best
    } catch { return $null }
}
function Move-SgToNewLocation([string]$newRoot) {
    # Copies the Sootglass application files to a roomier location and creates a
    # desktop shortcut there. Models/bin are NOT copied - the startup offer
    # in the new location downloads them fresh.
    try {
        New-Item -ItemType Directory -Path $newRoot -Force | Out-Null
        foreach($sub in @('models','bin','config','logs')){ New-Item -ItemType Directory -Path (Join-Path $newRoot $sub) -Force | Out-Null }
        $copied=@()
        foreach($f in (@(Get-ChildItem -LiteralPath $script:AppRoot -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'Sootglass-Studio.*' }) + @(Get-ChildItem -LiteralPath $script:AppRoot -File -Filter 'README.txt' -ErrorAction SilentlyContinue))){
            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $newRoot $f.Name) -Force
            $copied+=$f.Name
        }
        $oldConfig=Join-Path $script:AppRoot 'config\settings.json'
        if(Test-Path -LiteralPath $oldConfig){ Copy-Item -LiteralPath $oldConfig -Destination (Join-Path $newRoot 'config\settings.json') -Force }
        if($copied.Count -eq 0){ return $null }
        # Desktop shortcut pointing at the new copy.
        $desktop=[Environment]::GetFolderPath('Desktop')
        $target=$null
        foreach($cand in @('Sootglass-Studio.vbs','Sootglass-Studio.bat')){ if(Test-Path -LiteralPath (Join-Path $newRoot $cand) -PathType Leaf){ $target=(Join-Path $newRoot $cand); break } }
        if(-not $target){ return $null }
        $ws=New-Object -ComObject WScript.Shell
        $sc=$ws.CreateShortcut((Join-Path $desktop 'Sootglass Studio.lnk'))
        $sc.TargetPath=$target
        $sc.WorkingDirectory=$newRoot
        $sc.Description='Sootglass Studio'
        $sc.Save()
        return $newRoot
    } catch {
        return $null
    }
}
function Test-SgOfferStartupDownload([System.Windows.Forms.Form]$Owner) {
    # Startup completeness check: if the engine or the known model files are
    # missing, offer to download them right away so Sootglass works as intended.
    # Updates for already-installed files are NOT prompted here - they live in
    # the 'Update engine...' dialog.
    try {
        $enginePath=Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)
        $engineOk=Test-Path -LiteralPath $enginePath -PathType Leaf
        # v0.2.3: LOCAL FIRST. When the engine and every known model file are
        # present on disk, NOTHING can be 'not installed', so the remote size
        # lookup (4 network calls to huggingface.co, ~0.9 s) is not needed at
        # all - that was the last slow thing left in Sootglass's startup.
        $knownLocal=@(
            @{ Name='moss_image_sft_int8_convrot.safetensors'; Setting='DiffusionModelPath' },
            @{ Name='flux2-vae.safetensors'; Setting='VaePath' },
            @{ Name='Qwen3.5-9B-Q4_K_M.gguf'; Setting='LlmPath' },
            @{ Name='tokenizer_qwen3.5.json'; Setting='TokenizerPath' }
        )
        $allLocal=$true
        foreach($k in $knownLocal){
            $found=$false
            if($k.Setting -and $script:Settings.Contains($k.Setting)){
                $cand=Get-AbsoluteAppPath ([string]$script:Settings[$k.Setting])
                if($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)){ $found=$true }
            }
            if(-not $found){
                $mdir=Join-Path $script:AppRoot 'models'
                if(Test-Path -LiteralPath (Join-Path $mdir $k.Name) -PathType Leaf){ $found=$true }
            }
            if(-not $found){ $allLocal=$false; break }
        }
        if($engineOk -and $allLocal){ return }
        $missing=@()
        $modelsTotal=0
        $firstMissingUrl=''
        $infos=@(Get-SgModelUpdateInfo)
        foreach($i in $infos){
            if($i.Status -eq 'not installed'){
                $missing+=($i.Name+'  ('+(Format-SgModelSize $i.RemoteSize)+')')
                $modelsTotal+=$i.RemoteSize
                if(-not $firstMissingUrl){ $firstMissingUrl=[string]$i.RemoteUrl }
            }
        }
        if(-not $engineOk -or $missing.Count -gt 0){
            $lines=@()
            if(-not $engineOk){ $lines+='  - the engine (sd-cli.exe and its libraries) is missing' }
            foreach($m in $missing){ $lines+=('  - model '+$m+' is missing') }
            $est=''
            if($modelsTotal -gt 0 -and $firstMissingUrl){
                # v0.2.3: CACHED speed only - the startup offer must not
                # download 6 MB just to print an estimate. The real probe
                # runs later, when a download is actually confirmed.
                $spd=Get-SgCachedDownloadSpeed
                if($spd -gt 0){ $est=' At your measured speed ('+[math]::Round($spd,1)+' MB/s) this takes about '+[math]::Round($modelsTotal/1MB/$spd/60,0)+' minutes.' }
            }
            # Not enough room on Sootglass's current drive? Suggest a better place
            # first - a fresh install with models needs roughly 12 GB plus
            # the engine package and headroom.
            $needTotal=$modelsTotal+[int64](600MB)
            $driveRoot=[System.IO.Path]::GetPathRoot((Get-AbsoluteAppPath '.')).TrimEnd('\')
            try { $freeHere=(New-Object System.IO.DriveInfo($driveRoot)).AvailableFreeSpace } catch { $freeHere=[int64]::MaxValue }
            if($freeHere -lt $needTotal){
                $better=Find-SgRelocationDrive ($needTotal*2)
                if($better){
                    $suggested=Join-Path $better.Root 'Sootglass Studio'
                    $msg=("Sootglass is in a tight spot:`r`n`r`n`"{0}`" only has {1} free, but the missing files need about {2}.`r`n`r`nDrive {3} has {4} free. Move Sootglass there?`r`n`r`nSootglass will be copied to `"{5}`" and a desktop shortcut will be created - then the downloads run from the new place (this copy can be deleted afterwards)." -f $driveRoot,(Format-SgModelSize $freeHere 1),(Format-SgModelSize $needTotal 1),$better.Root.TrimEnd('\'),(Format-SgModelSize $better.Free 1),$suggested)
                    $answer=[System.Windows.Forms.MessageBox]::Show($Owner,$msg,'Better place for Sootglass',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
                    if($answer -eq [System.Windows.Forms.DialogResult]::Yes){
                        $newRoot=Move-SgToNewLocation $suggested
                        if($newRoot){
                            try { [void](Write-SgErrorLog 'Relocated Sootglass' ('New location: '+$newRoot)) } catch {}
                            $startAnswer=[System.Windows.Forms.MessageBox]::Show($Owner,("Sootglass was copied to `""+$newRoot+"`" and a desktop shortcut (Sootglass Studio) now points there.`r`n`r`nStart the new copy now? The downloads then run from the new place - you can close this old window and delete this old copy afterwards."),'Better place for Sootglass',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Information)
                            if($startAnswer -eq [System.Windows.Forms.DialogResult]::Yes){
                                $starter=Join-Path $newRoot 'Sootglass-Studio.vbs'
                                if(Test-Path -LiteralPath $starter -PathType Leaf){ Start-Process -FilePath 'wscript.exe' -ArgumentList ('"'+$starter+'"') } else { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$newRoot+'"') }
                                $Owner.Close()
                            }
                            return
                        }
                    }
                } else {
                    [System.Windows.Forms.MessageBox]::Show($Owner,("Sootglass is in a tight spot:`r`n`r`n`""+$driveRoot+"`" only has "+(Format-SgModelSize $freeHere 1)+" free, but the missing files need about "+(Format-SgModelSize $needTotal 1)+", and no other fixed drive has room either.`r`n`r`nFree up space (or plug in a larger drive) and start Sootglass again.`r`nYou can also continue now and install only what fits."),'Better place for Sootglass',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
                    return
                }
            }
            $msg=("Sootglass is not fully installed yet:`r`n`r`n"+(($lines) -join "`r`n")+"`r`n`r`nWithout the engine and model files Sootglass cannot generate images.`r`n`r`nDownload them now?"+$est+"`r`n(You can also do this later via 'Update engine...' in the header.)")
            $answer=[System.Windows.Forms.MessageBox]::Show($Owner,$msg,'Sootglass setup',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
            if($answer -eq [System.Windows.Forms.DialogResult]::Yes){ Show-SgEngineUpdateDialog $Owner }
        }
    } catch {}
}
# v0.3.5: quick precision switch. All model variants share the VAE, the
# tokenizer and the engine - switching needs ZERO downloads when the files
# are already in models\ (only the diffusion model and the LLM differ per
# precision). This dialog shows what is installed and switches instantly.
function Get-SgPrecisionInfo {
    # Returns one entry per precision: label, the diffusion + LLM file names,
    # and which of them are actually present on disk (settings path or
    # models\<name>).
    $defs=@(
        @{ Key='quantized'; Label='Quantized (default) - int8 diffusion + 4-bit Q4 LLM'; Diffusion='moss_image_sft_int8_convrot.safetensors'; Llm='Qwen3.5-9B-Q4_K_M.gguf' },
        @{ Key='q8';        Label='High quality - Q8 LLM (near-lossless)';               Diffusion='moss_image_sft_int8_convrot.safetensors'; Llm='Qwen3.5-9B-Q8_0.gguf' },
        @{ Key='bf16';      Label='Full 16-bit BF16 (best quality, ~28 GB)';             Diffusion='moss_image_sft_bf16.safetensors';         Llm='Qwen3.5-9B-BF16.gguf' }
    )
    $out=@()
    foreach($d in $defs){
        $modelsDir=Join-Path $script:AppRoot 'models'
        $diffPath=Join-Path $modelsDir $d.Diffusion; $llmPath=Join-Path $modelsDir $d.Llm
        $diffOk=(Test-Path -LiteralPath $diffPath -PathType Leaf) -and ((Get-Item -LiteralPath $diffPath -ErrorAction SilentlyContinue).Length -gt 0)
        $llmOk=(Test-Path -LiteralPath $llmPath -PathType Leaf) -and ((Get-Item -LiteralPath $llmPath -ErrorAction SilentlyContinue).Length -gt 0)
        if(-not $diffOk -and $script:Settings.Contains('DiffusionModelPath')){ $p=Get-AbsoluteAppPath ([string]$script:Settings['DiffusionModelPath']); if($p -and (Test-SgModelTargetName $p $d.Diffusion)){ $diffOk=$true; $diffPath=$p } }
        if(-not $llmOk -and $script:Settings.Contains('LlmPath')){ $p=Get-AbsoluteAppPath ([string]$script:Settings['LlmPath']); if($p -and (Test-SgModelTargetName $p $d.Llm)){ $llmOk=$true; $llmPath=$p } }
        $missing=@(); if(-not $diffOk){ $missing+=$d.Diffusion }; if(-not $llmOk){ $missing+=$d.Llm }
        $current=($script:Settings.Contains('LlmPath') -and ((Split-Path -Leaf (Get-AbsoluteAppPath ([string]$script:Settings['LlmPath']))) -eq $d.Llm))
        $out+=[pscustomobject]@{ Key=$d.Key; Label=$d.Label; Diffusion=$d.Diffusion; Llm=$d.Llm; Ready=($missing.Count -eq 0); Missing=$missing; Current=$current; DiffPath=$diffPath; LlmPath=$llmPath }
    }
    # plain return (no comma): the comma trick re-nests the array at every @() call site
    return $out
}
function Install-SgModelFiles([object[]]$ModelPlan,[string]$TempRoot,[string]$Stamp,[scriptblock]$OnProgress=$null,[object[]]$SettingsPlan=$null) {
    $installed=@()
    $settingsBefore=@{}
    try {
        $index=0
        foreach($mi in $ModelPlan){
            $index++
            if($OnProgress){ & $OnProgress $mi $index $ModelPlan.Count }
            $mTemp=[string]$mi.DownloadPath
            $downloadedInPlace=[bool]$mTemp
            if(-not $downloadedInPlace){
                $mTemp=Join-Path $TempRoot ('model-'+$mi.Name+'.part')
                [void](Save-SgWebFile ([string]$mi.RemoteUrl) $mTemp 7200)
            }
            if(-not (Test-Path -LiteralPath $mTemp -PathType Leaf)){ throw ('The '+$mi.Name+' download did not produce a file.') }
            $got=(Get-Item -LiteralPath $mTemp).Length
            if($got -le 0){ throw ('The '+$mi.Name+' download was empty (0 bytes).') }
            if($mi.RemoteSize -gt 0 -and $got -ne $mi.RemoteSize){ throw ('download size mismatch for '+$mi.Name+' (got '+(Format-SgModelSize $got)+', expected '+(Format-SgModelSize $mi.RemoteSize)+')') }
            $destModel=[string]$mi.LocalPath
            if(-not $destModel){ $destModel=Join-Path $script:AppRoot ('models\'+$mi.Name) }
            if(-not (Test-SgModelTargetName $destModel ([string]$mi.Name))){
                throw ('Model download target filename mismatch: '+[string]$mi.Name+' must not overwrite '+[System.IO.Path]::GetFileName($destModel))
            }
            $destDir=[System.IO.Path]::GetDirectoryName($destModel)
            if(-not (Test-Path -LiteralPath $destDir -PathType Container)){ New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
            $backupPath=''
            if(Test-Path -LiteralPath $destModel -PathType Leaf){
                $backupPath=Get-SgModelBackupPath $destModel $Stamp
                Move-Item -LiteralPath $destModel -Destination $backupPath -ErrorAction Stop
            }
            try {
                if($downloadedInPlace){ Move-Item -LiteralPath $mTemp -Destination $destModel -Force -ErrorAction Stop }
                else { Copy-Item -LiteralPath $mTemp -Destination $destModel -Force -ErrorAction Stop }
                if((Get-Item -LiteralPath $destModel).Length -ne $got){ throw ('installed file size mismatch for '+$mi.Name) }
            } catch {
                $copyError=$_.Exception.Message
                $restoreErrors=@()
                try { if(Test-Path -LiteralPath $destModel -PathType Leaf){ Remove-Item -LiteralPath $destModel -Force -ErrorAction Stop } } catch { $restoreErrors+=('could not remove incomplete '+$destModel+': '+$_.Exception.Message) }
                try { if($backupPath -and (Test-Path -LiteralPath $backupPath -PathType Leaf)){ Move-Item -LiteralPath $backupPath -Destination $destModel -Force -ErrorAction Stop } } catch { $restoreErrors+=('could not restore '+$destModel+': '+$_.Exception.Message) }
                if($restoreErrors.Count -gt 0){ throw ($copyError+'; '+($restoreErrors -join '; ')) }
                throw $copyError
            }
            $installed+= [pscustomobject]@{ Name=[string]$mi.Name; Path=$destModel; Backup=$backupPath }
            Remove-Item -LiteralPath $mTemp -Force -ErrorAction SilentlyContinue
        }
        $settingsPlanToApply=$ModelPlan
        if($SettingsPlan){ $settingsPlanToApply=$SettingsPlan }
        foreach($mi in $settingsPlanToApply){
            if([string]$mi.Setting -notin @('DiffusionModelPath','LlmPath')){ continue }
            $modelPath=[string]$mi.LocalPath
            if(-not $modelPath){
                $newFile=@($installed | Where-Object { $_.Name -eq [string]$mi.Name } | Select-Object -First 1)
                if($newFile.Count -gt 0){ $modelPath=[string]$newFile[0].Path }
                else { $modelPath=Join-Path $script:AppRoot ('models\'+$mi.Name) }
            }
            if(-not (Test-Path -LiteralPath $modelPath -PathType Leaf)){ throw ('The selected precision is incomplete: '+$mi.Name+' is not installed.') }
            if(-not $settingsBefore.ContainsKey([string]$mi.Setting)){
                $settingsBefore[[string]$mi.Setting]=[pscustomobject]@{ Exists=$script:Settings.Contains([string]$mi.Setting); Value=$script:Settings[[string]$mi.Setting] }
            }
            $script:Settings[[string]$mi.Setting]=Get-RelativeAppPath $modelPath
        }
        if($installed.Count -gt 0 -and -not (Save-Settings)){ throw 'The model files were installed, but Sootglass could not save the updated model paths.' }
        foreach($item in $installed){
            if($item.Backup){
                $oldSiblings=@(Get-ChildItem -LiteralPath ([System.IO.Path]::GetDirectoryName($item.Path)) -File -Filter (([System.IO.Path]::GetFileNameWithoutExtension($item.Path))+'.old-*') -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
                for($bi=3; $bi -lt $oldSiblings.Count; $bi++){
                    try { Remove-Item -LiteralPath $oldSiblings[$bi].FullName -Force -ErrorAction Stop } catch { [void](Write-SgErrorLog 'Model backup cleanup failed' ($oldSiblings[$bi].FullName+': '+$_.Exception.Message)) }
                }
            }
        }
        return ,$installed
    } catch {
        $installError=$_.Exception.Message
        $rollbackErrors=@()
        for($ii=$installed.Count-1; $ii -ge 0; $ii--){
            $item=$installed[$ii]
            try {
                if(Test-Path -LiteralPath $item.Path -PathType Leaf){ Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop }
                if($item.Backup -and (Test-Path -LiteralPath $item.Backup -PathType Leaf)){ Move-Item -LiteralPath $item.Backup -Destination $item.Path -Force -ErrorAction Stop }
            } catch { $rollbackErrors+=($item.Path+': '+$_.Exception.Message) }
        }
        foreach($key in $settingsBefore.Keys){
            if($settingsBefore[$key].Exists){ $script:Settings[$key]=$settingsBefore[$key].Value }
            else { [void]$script:Settings.Remove($key) }
        }
        # v0.3.54 audit C-10: the rolled-back settings MUST be re-persisted -
        # the first Save-Settings may have landed the NEW paths on disk, and a
        # rollback that only fixes memory would leave settings.json pointing
        # at files this rollback just removed.
        try {
            if(-not (Save-Settings)){ $installError=$installError+' (WARNING: settings.json still holds the new model paths after rollback - check it on the next start.)' }
        } catch { $installError=$installError+' (WARNING: settings.json could not be rolled back: '+$_.Exception.Message+')' }
        if($rollbackErrors.Count -gt 0){ throw ($installError+'; rollback incomplete for '+($rollbackErrors -join '; ')) }
        throw $installError
    }
}
function Show-SgModelVariantDownload([System.Windows.Forms.Form]$Owner,[string]$Variant,[object[]]$RequestedModels=$null) {
    if(@('quantized','q8','bf16') -notcontains $Variant){ throw ('Unsupported model precision: '+$Variant) }
    if($null -ne $script:GenState -and $script:GenState.IsRunning){
        [System.Windows.Forms.MessageBox]::Show($Owner,'A generation is running. Wait for it to finish (or cancel it) before downloading model files.','Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        return
    }
    $infos=@(Get-SgModelUpdateInfo $Variant)
    $modelPlan=@($infos | Where-Object { $_.Status -eq 'update available' -or $_.Status -eq 'not installed' })
    $requiredModels=@($infos | Where-Object { [string]$_.Setting -in @('DiffusionModelPath','LlmPath') })
    $unverified=@($requiredModels | Where-Object { $_.Status -notin @('update available','not installed','up to date') })
    if($unverified.Count -gt 0){
        $names=($unverified | ForEach-Object { $_.Name+': '+$_.Status }) -join "`r`n  "
        [System.Windows.Forms.MessageBox]::Show($Owner,("Sootglass could not verify every required model for this precision:`r`n`r`n  {0}`r`n`r`nCheck your connection and try again. No files were downloaded." -f $names),'Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        return
    }
    if($null -ne $RequestedModels){
        $selectedNames=@($RequestedModels | ForEach-Object { [string]$_.Name })
        $requiredPending=@($modelPlan | Where-Object { [string]$_.Setting -in @('DiffusionModelPath','LlmPath') })
        $notSelected=@($requiredPending | Where-Object { $selectedNames -notcontains [string]$_.Name })
        if($notSelected.Count -gt 0){
            $names=($notSelected | ForEach-Object { $_.Name }) -join "`r`n  "
            [System.Windows.Forms.MessageBox]::Show($Owner,("To switch precision safely, include every missing/updated diffusion and LLM file. Also select:`r`n`r`n  {0}`r`n`r`nNo files were downloaded." -f $names),'Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            return
        }
        $modelPlan=@($modelPlan | Where-Object { $selectedNames -contains [string]$_.Name })
        if($modelPlan.Count -eq 0){
            [System.Windows.Forms.MessageBox]::Show($Owner,'No model files are selected for download.','Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            return
        }
    }
    if($modelPlan.Count -eq 0){
        $failed=@($infos | Where-Object { $_.Status -eq 'check failed' -or $_.Status -eq 'no matching file at the source' })
        # v0.3.54 (user: 'all models are downloaded' felt like a lie): the radio
# list pre-selects the CURRENT precision, so 'this precision' must be
# NAMED here - plus a reminder about the other radios.
$message=$(if($failed.Count -gt 0){'Sootglass could not verify the model files with their sources. Check your connection and try again.'}else{('All model files for the precision "'+$Variant+'" are already installed. No download is needed.'+[char]13+[char]10+[char]13+[char]10+'If you meant another precision (e.g. full BF16), select that radio in the list above first.')})
        [System.Windows.Forms.MessageBox]::Show($Owner,$message,'Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        return
    }
    $modelsTotal=[int64]0
    foreach($mi in $modelPlan){ if($mi.RemoteSize -gt 0){ $modelsTotal += [int64]$mi.RemoteSize } }
    $spaceByRoot=@{}; $spaceCheckError=''
    foreach($mi in $modelPlan){
        if([int64]$mi.RemoteSize -le 0){ $spaceCheckError=('Sootglass could not determine the download size for '+$mi.Name+'.'); break }
        $destModel=[string]$mi.LocalPath
        if(-not $destModel){ $destModel=Join-Path $script:AppRoot ('models\'+$mi.Name) }
        if(-not (Test-SgModelTargetName $destModel ([string]$mi.Name))){
            $destModel=Join-Path $script:AppRoot ('models\'+$mi.Name)
            $mi.LocalPath=$destModel
        }
        $driveRoot=[System.IO.Path]::GetPathRoot($destModel)
        if(-not $driveRoot){ $spaceCheckError=('Sootglass could not identify the destination drive for '+$mi.Name+'.'); break }
        try {
            $rootKey=$driveRoot.TrimEnd('\').ToUpperInvariant()
            if(-not $spaceByRoot.ContainsKey($rootKey)){
                $driveInfo=New-Object System.IO.DriveInfo($driveRoot)
                if(-not $driveInfo.IsReady){ throw ('The destination drive '+$driveRoot+' is not ready.') }
                $spaceByRoot[$rootKey]=@{ Root=$driveRoot.TrimEnd('\'); Available=[int64]$driveInfo.AvailableFreeSpace; Needed=[int64]0 }
            }
            $spaceEntry=$spaceByRoot[$rootKey]
            $spaceEntry.Needed=[int64]$spaceEntry.Needed+[int64]$mi.RemoteSize
        } catch { $spaceCheckError=$_.Exception.Message; break }
    }
    if($spaceCheckError){
        [System.Windows.Forms.MessageBox]::Show($Owner,("Sootglass could not verify the required free disk space:`r`n`r`n"+$spaceCheckError+"`r`n`r`nNo files were downloaded."),'Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        return
    }
    $spaceLines=@(); $spaceShortages=@(); $spaceMargin=[int64](512MB)
    foreach($spaceEntry in $spaceByRoot.Values){
        $needed=[int64]$spaceEntry.Needed+$spaceMargin
        $line=($spaceEntry.Root+': need '+(Format-SgModelSize $needed)+' (including 512 MB safety margin), available '+(Format-SgModelSize $spaceEntry.Available))
        $spaceLines+=$line
        if([int64]$spaceEntry.Available -lt $needed){ $spaceShortages+=$line }
    }
    if($spaceShortages.Count -gt 0){
        [System.Windows.Forms.MessageBox]::Show($Owner,("There is not enough free disk space for these model files:`r`n`r`n  "+($spaceShortages -join "`r`n  ")+"`r`n`r`nFree up space and try again. No files were downloaded."),'Not enough disk space',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        return
    }
    $downloadLines=($modelPlan | ForEach-Object { '  '+$_.Name+'  ('+(Format-SgModelSize $_.RemoteSize)+')' }) -join "`r`n"
    $confirmText="Download and install these model files only?`r`n`r`n{0}`r`n`r`nTotal download: {1}`r`nAvailable disk space:`r`n  {2}`r`n`r`nThe installed engine and graphics runtime (NVIDIA/CUDA, AMD/ROCm, Intel/SYCL, or other backend) will be left unchanged and will not be downloaded again. Existing model files will be kept as backups." -f $downloadLines,(Format-SgModelSize $modelsTotal),($spaceLines -join "`r`n  ")
    $answer=[System.Windows.Forms.MessageBox]::Show($Owner,$confirmText,'Download model files',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
    if($answer -ne [System.Windows.Forms.DialogResult]::Yes){ return }
    $busy=@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue)
    if($busy.Count -gt 0){
        [System.Windows.Forms.MessageBox]::Show($Owner,'sd-cli or sd-server is currently running. Wait for it to finish and try again.','Model download',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        return
    }
    $stamp=Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    try {
        foreach($mi in $modelPlan){
            $destModel=[string]$mi.LocalPath
            if(-not $destModel){ $destModel=Join-Path $script:AppRoot ('models\'+$mi.Name); $mi.LocalPath=$destModel }
            $destDir=[System.IO.Path]::GetDirectoryName($destModel)
            if(-not (Test-Path -LiteralPath $destDir -PathType Container)){ New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
            # v0.3.54: STABLE temp name (was a fresh guid per attempt): the
            # parallel downloader keeps its .partN resume files beside the
            # temp, so a cancelled or crashed attempt can be RESUMED by the
            # next 'Download missing...' instead of re-downloading 28 GB.
            $mi | Add-Member -NotePropertyName DownloadPath -NotePropertyValue ($destModel+'.download.part') -Force
        }
    } catch {
        foreach($mi in $modelPlan){ if([string]$mi.DownloadPath){ Remove-Item -LiteralPath ([string]$mi.DownloadPath) -Force -ErrorAction SilentlyContinue } }
        [System.Windows.Forms.MessageBox]::Show($Owner,("The model destination could not be prepared:`r`n`r`n"+$_.Exception.Message),'Model download failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
        return
    }
    $downloadCode=@'
param($ModelPlan,$UiState)
$ErrorActionPreference='Stop'
try {
    [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
    for($index=0;$index -lt $ModelPlan.Count;$index++){
        if($UiState['CancelRequested']){ throw 'Download cancelled by user.' }
        $mi=$ModelPlan[$index]
        $outFile=[string]$mi.DownloadPath
        $UiState['Index']=$index+1; $UiState['Count']=$ModelPlan.Count
        $UiState['Name']=[string]$mi.Name; $UiState['Bytes']=[long]0
        $UiState['Total']=[long]$mi.RemoteSize; $UiState['Phase']='Connecting'
        $UiState['StartUtc']=$null; $UiState['Mbps']=0.0; $UiState['PartSizes']=@{}
        # NO wipe here: the existing temp is the resume point. A completed
        # temp is verified against the publisher SHA-256 and reused.
        $downloaded=$false
        try {
            $existingComplete=$false
            if((Test-Path -LiteralPath $outFile -PathType Leaf) -and [int64]$mi.RemoteSize -gt 0){
                $existingLen=[long](Get-Item -LiteralPath $outFile).Length
                if($existingLen -eq [int64]$mi.RemoteSize){
                    $UiState['Bytes']=$existingLen
                    $UiState['Total']=[int64]$mi.RemoteSize
                    $UiState['Phase']='Verifying completed file'
                    $existingSha=Get-SgRemoteSha256 ([string]$mi.RemoteUrl) 60
                    if($existingSha -and (Test-SgFileSha256 $outFile $existingSha)){
                        $existingComplete=$true
                        $UiState['Phase']='File ready'
                    }
                }
            }
            if(-not $existingComplete){
                $progressCallback={
                    param($cbBytes,$cbTotal,$cbMbps)
                    if($UiState['CancelRequested']){ return $true }
                    $UiState['Bytes']=[long]$cbBytes
                    if($cbTotal -gt 0){ $UiState['Total']=[long]$cbTotal }
                    $UiState['Mbps']=[double]$cbMbps
                    if(-not $UiState['StartUtc']){ $UiState['StartUtc']=[datetime]::UtcNow }
                    $UiState['Phase']='Downloading'
                    return $false
                }.GetNewClosure()
                [void](Save-SgWebFile ([string]$mi.RemoteUrl) $outFile 7200 $progressCallback -SgNoUiPump -ExternalState $UiState)
                $downloaded=$true
            }
        } catch {
            if($UiState['CancelRequested']){ throw }
            throw
        }
        if(-not (Test-Path -LiteralPath $outFile -PathType Leaf)){ throw ('The '+$mi.Name+' download did not produce a file.') }
        $got=[long](Get-Item -LiteralPath $outFile).Length
        if($got -le 0){ throw ('The '+$mi.Name+' download was empty.') }
        if([int64]$mi.RemoteSize -gt 0 -and $got -ne [int64]$mi.RemoteSize){ throw ('download size mismatch for '+$mi.Name) }
        $UiState['Bytes']=$got; $UiState['Phase']='File ready'
    }
    if($UiState['CancelRequested']){ throw 'Download cancelled by user.' }
    $UiState['Ok']=$true
} catch {
    $UiState['Ok']=$false
    $UiState['Cancelled']=[bool]$UiState['CancelRequested']
    if($UiState['Cancelled']){ $UiState['Error']='Download cancelled by user.' }
    else { $UiState['Error']=$_.Exception.Message }
} finally {
    $UiState['CurrentRequest']=$null
    $UiState['CurrentProcess']=$null
    $UiState['Done']=$true
}
'@

    $progress=New-Object System.Windows.Forms.Form
    $progress.Text='Downloading model files'; $progress.ClientSize=New-Object System.Drawing.Size(420,116); $progress.StartPosition='CenterParent'; $progress.FormBorderStyle='FixedDialog'; $progress.ControlBox=$false; $progress.ShowInTaskbar=$false
    $progressLabel=New-Object System.Windows.Forms.Label; $progressLabel.Location=New-Object System.Drawing.Point(12,10); $progressLabel.Size=New-Object System.Drawing.Size(396,30); $progressLabel.AutoEllipsis=$true; $progress.Controls.Add($progressLabel)
    $progressBar=New-Object System.Windows.Forms.ProgressBar; $progressBar.Location=New-Object System.Drawing.Point(12,44); $progressBar.Size=New-Object System.Drawing.Size(396,20); $progressBar.Style='Continuous'; $progress.Controls.Add($progressBar)
    $cancelBtn=Add-Button $progress 'Cancel download' 292 76 116 28; $cancelBtn.AccessibleName='Cancel model download'
    $state=[System.Collections.Hashtable]::Synchronized((New-Object System.Collections.Hashtable))
    $state['Done']=$false; $state['Ok']=$false; $state['Cancelled']=$false; $state['CancelRequested']=$false
    $state['Error']=''; $state['Bytes']=[long]0; $state['Total']=[long]0; $state['Index']=0; $state['Count']=$modelPlan.Count
    $state['Name']=''; $state['Phase']='Starting'; $state['CurrentRequest']=$null; $state['CurrentProcess']=$null
    $state['StartUtc']=$null; $state['Mbps']=0.0; $state['PartSizes']=@{}
    $runner=$null; $job=$null; $timer=$null
    $script:SgModelDownload=@{
        Active=$true; State=$state; ModelPlan=$modelPlan; SettingsPlan=$requiredModels
        Stamp=$stamp; Runner=$null; Job=$null; Timer=$null; Form=$progress; Label=$progressLabel
        Progress=$progressBar; CancelButton=$cancelBtn; Owner=$Owner
    }
    try {
        # v0.3.54: the worker runspace must SEE the parallel downloader.
        # [powershell]::Create() gets a fresh default session - the app's
        # functions are invisible there - so the two downloader functions are
        # copied in by name (their definition text, same trick the worker's
        # own code uses as an embedded script; no files on disk needed).
        $iss=[System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
        # (Get-Command).Definition = the BODY: ${function:...}[string]-cast returns just the
        # name, which made the injected 'function' silently re-define nothing.
        $iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Save-SgWebFileParallel',(Get-Command -Name Save-SgWebFileParallel).Definition))
        $iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Save-SgWebFile',(Get-Command -Name Save-SgWebFile).Definition))
# v0.3.54 (audit D-1, MiMo CRITICAL): the worker fallback path calls Get-SgRemoteSha256/
# Test-SgFileSha256 - inject their BODIES too (same ISS rule: (Get-Command).Definition,
# never [string]${function:...}), or every <32 MB / non-range model download in the
# background worker dies with 'command not found' before transferring a byte.
$iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Get-SgRemoteSha256',(Get-Command -Name Get-SgRemoteSha256).Definition))
$iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Test-SgFileSha256',(Get-Command -Name Test-SgFileSha256).Definition))
        $runner=[powershell]::Create($iss)
        [void]$runner.AddScript($downloadCode).AddArgument($modelPlan).AddArgument($state)
        $job=$runner.BeginInvoke()
        $script:SgModelDownload['Runner']=$runner; $script:SgModelDownload['Job']=$job
        $timer=New-Object System.Windows.Forms.Timer; $timer.Interval=250
        $script:SgModelDownload['Timer']=$timer
        $timer.Add_Tick({
            $dl=$script:SgModelDownload
            if(-not $dl -or -not $dl['Active']){ return }
            $st=$dl['State']
            if(-not $st['Done']){
                $etaTxt=''
                try {
                    if([string]$st['Phase'] -eq 'Downloading' -and [double]$st['Mbps'] -gt 0.01 -and [long]$st['Total'] -gt 0){
                        $remaining=[long]$st['Total']-[long]$st['Bytes']
                        $etaSeconds=$remaining/1MB/[double]$st['Mbps']
                        # The three-second speed window already suppresses the
                        # initial zero-rate sample. Keep the final countdown
                        # visible once a valid ETA reaches ten seconds.
                        if($etaSeconds -ge 10){ $etaTxt=' - about '+(Format-SgEta $etaSeconds)+' left' }
                    }
                } catch {}
                $phase=[string]$st['Phase']
                if($phase -eq 'Assembling model file'){
                    $dl['Label'].Text=('Downloading '+$st['Index']+' of '+$st['Count']+': '+$st['Name']+' - assembling model file, please wait...')
                } elseif($phase -eq 'Verifying SHA-256, please wait...'){
                    $dl['Label'].Text=('Downloading '+$st['Index']+' of '+$st['Count']+': '+$st['Name']+' - verifying SHA-256, please wait...')
                } else {
                    $dl['Label'].Text=('Downloading '+$st['Index']+' of '+$st['Count']+': '+$st['Name']+' - '+(Format-SgModelSize $st['Bytes'])+' of '+(Format-SgModelSize $st['Total'])+$etaTxt)
                }
                if([string]$st['Phase'] -eq 'Retrying with curl'){
                    $dl['Progress'].Style='Marquee'; $dl['Progress'].MarqueeAnimationSpeed=25
                } else {
                    if($dl['Progress'].Style -ne 'Continuous'){ $dl['Progress'].Style='Continuous' }
                    if([long]$st['Total'] -gt 0){ $dl['Progress'].Value=[Math]::Min(100,[int](([long]$st['Bytes']*100)/[long]$st['Total'])) }
                }
                return
            }
            $dl['Timer'].Stop()
            try { [void]$dl['Runner'].EndInvoke($dl['Job']) } catch {
                if(-not $st['Error']){ $st['Error']=$_.Exception.Message; $st['Ok']=$false }
            }
            try { $dl['Runner'].Dispose() } catch {}
            $dl['Runner']=$null; $dl['Job']=$null
            if($st['Cancelled']){
                # v0.3.54 (user: 'I can't make it resume download'): cancel now
                # KEEPS the temp + its .partN resume files - the next click on
                # 'Download missing...' continues from the bytes on disk
                # (the worker ranges from the current temp size).
                $dl['Active']=$false; $dl['Progress'].Visible=$false
                $dl['Label'].Text='Download cancelled - kept for resume. Click Download missing... to continue.'
                $resumeNote=''
                try {
                    $kept=0L
                    foreach($mi in $dl['ModelPlan']){
                        $base=[string]$mi.DownloadPath
                        try { if(Test-Path -LiteralPath $base -PathType Leaf){ $kept+=(Get-Item -LiteralPath $base).Length } } catch {}
                        # A cancelled parallel transfer keeps its range
                        # files. Include them in the retained-byte report.
                        try {
                            $rangeDir=[System.IO.Path]::GetDirectoryName($base)
                            $rangePrefix=[System.IO.Path]::GetFileName($base)+'.part'
                            foreach($rf in @(Get-ChildItem -LiteralPath $rangeDir -Filter ($rangePrefix+'*') -File -ErrorAction SilentlyContinue)){ $kept+=[long]$rf.Length }
                        } catch {}
                    }
                    if($kept -gt 0){ $resumeNote=' ('+[math]::Round($kept/1MB,0)+' MB kept)' }
                } catch {}
                if($resumeNote){ $dl['Label'].Text=('Download cancelled - '+$resumeNote.Trim(' ()')+' kept. Click Download missing... to continue.') }
                $dl['CancelButton'].Text='Close'; $dl['CancelButton'].Enabled=$true
                $dl['Form'].AcceptButton=$dl['CancelButton']
                return
            }
            if(-not $st['Ok']){
                # v0.3.54: a FAILED download also keeps the temp for resume -
                # only a completed-but-corrupt file (sha mismatch) is deleted,
                # and the downloader itself already handles that.
                $dl['Active']=$false
                [System.Windows.Forms.MessageBox]::Show($dl['Owner'],("The model download failed:`r`n`r`n"+[string]$st['Error']+"`r`n`r`nNo model files were installed. The engine and graphics runtime were not changed."),'Model download failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
                $dl['Form'].Close()
                return
            }
            $dl['CancelButton'].Enabled=$false; $dl['CancelButton'].Text='Installing...'
            $dl['Label'].Text='Download complete. Installing model files and updating settings...'
            $dl['Progress'].Style='Marquee'; $dl['Progress'].MarqueeAnimationSpeed=25
            [System.Windows.Forms.Application]::DoEvents()
            try {
                $installed=Install-SgModelFiles -ModelPlan $dl['ModelPlan'] -TempRoot $script:AppRoot -Stamp $dl['Stamp'] -SettingsPlan $dl['SettingsPlan'] -OnProgress {
                    param($mi,$index,$count)
                    $dl=$script:SgModelDownload
                    $dl['Label'].Text=('Installing model '+$index+' of '+$count+': '+$mi.Name)
                    [System.Windows.Forms.Application]::DoEvents()
                }
                $done=($installed | ForEach-Object { $_.Name }) -join "`r`n  "
                $dl['Active']=$false
                [System.Windows.Forms.MessageBox]::Show($dl['Owner'],("Model files installed successfully:`r`n`r`n  {0}`r`n`r`nThe engine and graphics runtime were not downloaded or changed. The new precision takes effect on the next generation." -f $done),'Models installed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
                $dl['Form'].Close()
            } catch {
                # v0.3.54: the INSTALL failed after download - keep the temps,
                # the download itself was fine (a re-install does not re-download).
                $dl['Active']=$false
                [System.Windows.Forms.MessageBox]::Show($dl['Owner'],("The model install failed:`r`n`r`n"+$_.Exception.Message+"`r`n`r`nThe engine and graphics runtime were not changed."),'Model download failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
                $dl['Form'].Close()
            }
        })
        $cancelBtn.Add_Click({
            $dl=$script:SgModelDownload
            if($dl -and $dl['Active']){
                # v0.3.45 (hardening): never index a possibly-null state
                # (same crash class as the engine-update $movedExtras fix) -
                # the state can be briefly re-created between phases.
                $st=$dl['State']
                if($st){
                    $st['CancelRequested']=$true
                    try { if($st['CurrentRequest']){ $st['CurrentRequest'].Abort() } } catch {}
                    try { if($st['CurrentProcess'] -and -not $st['CurrentProcess'].HasExited){ $st['CurrentProcess'].Kill() } } catch {}
                }
                $dl['Label'].Text='Cancelling download...'
                $dl['CancelButton'].Text='Cancelling...'; $dl['CancelButton'].Enabled=$false
                $dl['Progress'].Style='Marquee'; $dl['Progress'].MarqueeAnimationSpeed=25
                return
            }
            if($dl){ $dl['Form'].Close() }
        })
        $progress.Add_FormClosing({
            $dl=$script:SgModelDownload
            if($dl -and $dl['Active']){
                $_.Cancel=$true
                $dl['CancelButton'].PerformClick()
            }
        })
        $timer.Start()
        if($Owner){ [void]$progress.ShowDialog($Owner) } else { [void]$progress.ShowDialog() }
    } catch {
        if($state){ $state['CancelRequested']=$true; try { if($state['CurrentRequest']){ $state['CurrentRequest'].Abort() } } catch {}; try { if($state['CurrentProcess'] -and -not $state['CurrentProcess'].HasExited){ $state['CurrentProcess'].Kill() } } catch {} }
        if($runner){ try { $runner.Stop() } catch {}; try { $runner.Dispose() } catch {} }
        foreach($mi in $modelPlan){ try { Remove-Item -LiteralPath ([string]$mi.DownloadPath) -Force -ErrorAction SilentlyContinue } catch {} }
        [System.Windows.Forms.MessageBox]::Show($Owner,("The model download could not be started:`r`n`r`n"+$_.Exception.Message),'Model download failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
    } finally {
        if($timer){ try { $timer.Stop(); $timer.Dispose() } catch {} }
        if($runner){ try { $runner.Dispose() } catch {} }
        if($progress -and -not $progress.IsDisposed){ $progress.Dispose() }
        $script:SgModelDownload=$null
    }
}
function Show-SgSwitchModels([System.Windows.Forms.Form]$Owner=$null) {
    $g=New-Object System.Windows.Forms.Form
    $g.Text='Switch models (precision)'
    $g.ClientSize=New-Object System.Drawing.Size(760,420); $g.MinimumSize=New-Object System.Drawing.Size(776,459); $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false
    $g.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
    $cText=[System.Drawing.Color]::FromArgb(230,236,245); $cMuted=[System.Drawing.Color]::FromArgb(145,161,185); $cGreen=[System.Drawing.Color]::FromArgb(125,205,164); $cRed=[System.Drawing.Color]::FromArgb(224,138,138)
    $ttl=New-Object System.Windows.Forms.Label; $ttl.Text='SWITCH MODELS  -  pick the precision to use'; $ttl.Font=New-Object System.Drawing.Font('Segoe UI Semibold',13,[System.Drawing.FontStyle]::Bold); $ttl.AutoSize=$true; $ttl.Location=New-Object System.Drawing.Point(12,10); $g.Controls.Add($ttl)
    $sub=New-Object System.Windows.Forms.Label; $sub.Text='All precisions share the VAE, the tokenizer and the engine - only the diffusion model and the LLM differ. Switching to an installed precision is INSTANT (no download). Missing files can be fetched from here.'
    $sub.Location=New-Object System.Drawing.Point(12,40); $sub.Size=New-Object System.Drawing.Size(720,36); $sub.ForeColor=$cMuted; $g.Controls.Add($sub)
    $infos=Get-SgPrecisionInfo
    if($infos.Count -eq 1 -and $infos[0] -is [array]){ $infos=$infos[0] }
    $radios=@(); $row=0
    foreach($inf in $infos){
        $displayLabel=[string]$inf.Label
        if([string]$inf.Key -eq 'quantized') { $displayLabel='Quantized (default) - int8 diffusion + 4-bit Q4 LLM' }
        elseif([string]$inf.Key -eq 'q8') { $displayLabel='High quality - Q8 LLM (near-lossless)' }
        elseif([string]$inf.Key -eq 'bf16') { $displayLabel='Full 16-bit BF16 - best quality, about 28 GB' }
        $rb=New-Object System.Windows.Forms.RadioButton; $rb.Text=$displayLabel
        $rb.Location=New-Object System.Drawing.Point(14,(90+$row*68)); $rb.Size=New-Object System.Drawing.Size(700,34); $rb.ForeColor=$cText; $rb.Checked=$inf.Current; $rb.AccessibleName=('Select model precision: '+$inf.Label); $rb.TabIndex=$row; $rb.AutoEllipsis=$true; $g.Controls.Add($rb); $radios+=$rb
        $stat=New-Object System.Windows.Forms.Label
        $stat.Text=$(if($inf.Current){ $(if($inf.Ready){'IN USE - ready'}else{'IN USE - FILES MISSING!'}) } elseif($inf.Ready){'Installed - click Use selected to switch instantly'} else {'Not installed - use Download missing... to install'})
        $stat.Location=New-Object System.Drawing.Point(34,(124+$row*68)); $stat.Size=New-Object System.Drawing.Size(680,22); $stat.ForeColor=$(if($inf.Ready){$cGreen}else{$cRed}); $g.Controls.Add($stat)
        $row++
    }
    $status=New-Object System.Windows.Forms.Label; $status.Location=New-Object System.Drawing.Point(12,300); $status.Size=New-Object System.Drawing.Size(720,40); $status.ForeColor=$cMuted; $g.Controls.Add($status)
    $useBtn=Add-Button $g 'Use selected' 12 348 140 34; $useBtn.AccessibleName='Use selected model precision'; $useBtn.TabIndex=3; $useBtn.FlatStyle='Flat'; $useBtn.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $useBtn.ForeColor=[System.Drawing.Color]::White
    $getBtn=Add-Button $g 'Download missing...' 164 348 180 34; $getBtn.FlatStyle='Flat'; $getBtn.AccessibleName='Download missing model files'; $getBtn.TabIndex=4
    $closeBtn=Add-Button $g 'Close' 356 348 88 34; $closeBtn.FlatStyle='Flat'; $closeBtn.AccessibleName='Close model precision dialog'
    # v0.3.46 tooltip audit: model picker actions.
    $smTip=New-Object System.Windows.Forms.ToolTip; $smTip.AutoPopDelay=300000; $smTip.InitialDelay=300; Add-SgTipDispose $smTip $useBtn
    $smTip.SetToolTip($useBtn,'Set the selected model file as the active checkpoint for generation.')
    $smTip.SetToolTip($getBtn,'Download every model file that is missing from the models folder.'); $closeBtn.TabIndex=5
    $useBtn.Add_Click({
        $sel=$null
        for($i=0;$i -lt $radios.Count;$i++){ if($radios[$i].Checked){ $sel=@($infos)[$i] } }
        if(-not $sel){ return }
        if(-not $sel.Ready){
            $status.Text=('This precision is not downloaded yet. Use Download missing... to fetch only its model files - or pick an installed one.')
            return
        }
        try {
            $script:Settings['DiffusionModelPath']=Get-RelativeAppPath $sel.DiffPath
            $script:Settings['LlmPath']=Get-RelativeAppPath $sel.LlmPath
            if(Save-Settings){
                $status.Text=('Switched to: '+$sel.Label+'. Takes effect on the next generation.')
            }
        } catch { $status.Text=('Switch failed: '+$_.Exception.Message) }
    })
    $getBtn.Add_Click({
        $sel=$null
        for($i=0;$i -lt $radios.Count;$i++){ if($radios[$i].Checked){ $sel=@($infos)[$i] } }
        if(-not $sel){ return }
        $g.Close()
        Show-SgModelVariantDownload $Owner $sel.Key
    })
    $closeBtn.Add_Click({$g.Close()})
    Enable-SgKeyToggle $g 0x4B  # v0.3.57: Ctrl+K closes too
    [void]$g.ShowDialog($Owner)
    $g.Dispose()
}

# v0.3.5: resilient download helper - Invoke-RestMethod/WebRequest on the
# legacy .NET stack intermittently gets HTTP 504 from GitHub; curl.exe
# (bundled with Windows) gets through. Two IWR attempts, then curl fallback.
function Format-SgEta([double]$Seconds) {
    if($Seconds -le 0 -or $Seconds -gt 86400){ return '' }
    $s=[int][math]::Round($Seconds)
    if($s -ge 3600){ return ('{0}:{1:d2}:{2:d2}' -f [int]([math]::Floor($s/3600)),[int]([math]::Floor(($s%3600)/60)),[int]($s%60)) }
    return ('{0}:{1:d2}' -f [int]([math]::Floor($s/60)),[int]($s%60))
}
# v0.3.54: IDM-style parallel download. One HTTP stream is often throttled
# per-connection by the server or router; several range requests in parallel
# each carry their own share, so large model downloads can be several times
# faster. Everything here is automatic:
#   - a HEAD probe decides whether the server supports ranges (Accept-Ranges)
#     and whether the file is big enough to be worth it (< 32 MB: not worth it)
#   - the connection count comes from the size (4 / 8 / 10, capped)
#   - no range support or any probe problem: returns $null and the caller
#     falls back to the single-stream path unchanged.
# Every part updates one shared counter; the UI callback is invoked here in
# the main thread on a 200 ms schedule (same UX as before), and Cancel works
# by setting a shared flag the workers check between chunks.
# v0.3.54 (audit C-4/C-5): shared digest fetch/verify for every transport.
# HF LFS publishes the sha256 as X-Linked-ETag on the pre-redirect answer;
# capture it with a 1-byte range probe (same trick the parallel path uses).
function Get-SgRemoteSha256([string]$Url,[int]$TimeoutSec){
    try {
        $rq=[System.Net.HttpWebRequest]::Create($Url)
        $rq.Method='GET'; $rq.AllowAutoRedirect=$false; $rq.Timeout=$TimeoutSec*1000; $rq.ReadWriteTimeout=$TimeoutSec*1000
        $rq.UserAgent='Sootglass-Studio'; $rq.AddRange([int64]0,[int64]0)
        $rp=$rq.GetResponse()
        try {
            $et=[string]$rp.Headers['X-Linked-ETag']
            if($et -match '^"?([0-9a-fA-F]{64})"?$'){ return $Matches[1].ToLowerInvariant() }
        } finally { $rp.Close() }
    } catch {}
    return $null
}
function Test-SgFileSha256([string]$Path,[string]$Sha256){
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){ return $false }
    $h=[System.Security.Cryptography.SHA256]::Create()
    try {
        $f=[System.IO.File]::OpenRead($Path)
        try { return ([BitConverter]::ToString($h.ComputeHash($f)).Replace('-','').ToLowerInvariant() -eq $Sha256.ToLowerInvariant()) }
        finally { $f.Dispose() }
    } finally { $h.Dispose() }
}
function Save-SgWebFileParallel([string]$Url,[string]$OutFile,[int]$TimeoutSec,[scriptblock]$OnProgress=$null,[int]$SgRetryDepth=0,[hashtable]$ExternalState=$null){
    # Set this BEFORE the probes and transfer requests. HttpWebRequest
    # creates a separate ServicePoint for redirected CDN hosts, and .NET
    # Framework defaults every ServicePoint to only two connections.
    try { [System.Net.ServicePointManager]::DefaultConnectionLimit=16 } catch {}
    try { [System.Net.ServicePointManager]::Expect100Continue=$false } catch {}
    # Probe with a GET of ONE byte (Range: bytes=0-0) instead of HEAD:
    # HEAD is what some hosts (some HuggingFace CDN edges) reject with 401/403
    # while accepting range GETs fine, so a HEAD probe would wrongly push
    # every big HuggingFace model onto the slow single-stream path. A 206
    # answer with Content-Range 'bytes 0-0/TOTAL' proves both things at once:
    # ranges work AND the exact total size. The single byte costs nothing.
    # The FIRST hop is made with redirects DISABLED so those headers remain
    # visible (HttpWebRequest exposes the FINAL response's headers): for a
    # HuggingFace LFS file the redirect answer carries X-Linked-ETag = the
    # file's SHA-256 - a free, server-side integrity check for every model
    # download. GitHub zips keep their own Test-SgZipDigest sha256 check.
    $probe=$null; $total=0L; $ranges=$false; $shaExpected=''
    try {
        [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
        $probe=[System.Net.HttpWebRequest]::Create($Url)
        $probe.Method='GET'; $probe.Timeout=30000; $probe.ReadWriteTimeout=30000
        $probe.UserAgent='Sootglass-Studio'; $probe.AllowAutoRedirect=$false
        $probe.AddRange([int64]0,[int64]0)
        $pres=$probe.GetResponse()
        try {
            $etag=[string]$pres.Headers['X-Linked-ETag']
            if($etag -match '^"([0-9a-fA-F]{64})"$'){ $shaExpected=$Matches[1].ToLowerInvariant() }
        } finally { $pres.Close() }
    } catch {
        # a host that rejects even a 1-byte range GET gets the single-stream
        # path, unchanged.
        return $null
    } finally { try { $probe.Abort() } catch {} }
    # second probe hop (or first, for hosts without a redirect chain): with
    # redirects allowed to read the real Content-Range
    try {
        $probe2=[System.Net.HttpWebRequest]::Create($Url)
        $probe2.Method='GET'; $probe2.Timeout=30000; $probe2.ReadWriteTimeout=30000
        $probe2.UserAgent='Sootglass-Studio'; $probe2.AllowAutoRedirect=$true
        $probe2.AddRange([int64]0,[int64]0)
        $pres2=$probe2.GetResponse()
        try {
            $cr=[string]$pres2.Headers['Content-Range']
            if($pres2.StatusCode -eq [System.Net.HttpStatusCode]::PartialContent -and $cr -match '/(\d+)$'){
                $ranges=$true; $total=[long]$Matches[1]
                # non-HF hosts that answer ranges directly (GitHub): the ETag
                # of some LFS mirrors is the sha256 too - accept a bare 64-hex
                # ETag as well, otherwise stay on the size check only.
                if(-not $shaExpected){
                    $etag2=[string]$pres2.Headers['ETag']
                    if($etag2 -match '^"([0-9a-fA-F]{64})"$'){ $shaExpected=$Matches[1].ToLowerInvariant() }
                }
            }
        } finally { $pres2.Close() }
    } catch {
        return $null
    } finally { try { $probe2.Abort() } catch {} }
    if(-not $ranges -or $total -lt 32MB){ return $null }
    $parts=4
    if($total -ge 512MB){ $parts=10 } elseif($total -ge 128MB){ $parts=8 }
    $span=[long]([math]::Floor($total / $parts)); if(($total % $parts) -ne 0){ $span++ }
    if($span -lt 1MB){ return $null }
    $state=[hashtable]::Synchronized(@{ Bytes=[long]0; Cancel=$false; Error=''; PartSizes=@{} })
    # v0.3.54 (user: 'can we auto-resume if a download goes bad?'): each part
    # keeps its own .partN file; a worker that finds an existing part file
    # resumes from that byte offset (append + a range starting there), so a
    # retry after a dropped connection only re-fetches the missing tail of
    # the broken parts. A finished part (exact expected size) is skipped
    # entirely. The part files live beside the output file and are deleted
    # once the concat succeeds.
    $worker={
        param($Url,$Start,$End,$PartPath,$TimeoutSec,$State,$Total0,$Gen,$ConnectionLimit,$PartIndex,$ExternalState)
        if($State['Gen'] -ne $Gen){ return }  # audit C-7: a stale worker from a superseded round must not write into the new round's part files
        $retries=0
        while($retries -le 2){
            try {
                # Cancellation must be checked BEFORE opening a request.
                # Without this gate, workers queued behind the host's
                # connection limit start only after the two active workers
                # are cancelled, then create/fill their part files before
                # noticing cancellation at the first read.
                if($State['Cancel']){ return }
                [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
                $offset=[int64]0
                if(Test-Path -LiteralPath $PartPath -PathType Leaf){ $offset=(Get-Item -LiteralPath $PartPath).Length }
                # INCLUSIVE range: a complete part is exactly (End-Start+1) bytes
                if($offset -ge ($End-$Start+1)){ return } # part already complete
                if($offset -gt ($End-$Start+1)){ throw ('part file is longer than its range: '+$PartPath) }
                if($State['Cancel']){ return }
                $req=[System.Net.HttpWebRequest]::Create($Url)
                try { $req.ServicePoint.ConnectionLimit=[int]$ConnectionLimit } catch {}
                $req.Method='GET'; $req.Timeout=$TimeoutSec*1000; $req.ReadWriteTimeout=60000
                $req.UserAgent='Sootglass-Studio'; $req.AllowAutoRedirect=$true
                $req.AddRange([int64]($Start+$offset),[int64]$End)
                $resp=$req.GetResponse()
                try {
                    if($State['Cancel']){ return }
                    # v0.3.54 audit C-6: a server that answers 200 (ignoring the
                    # range) would write the WHOLE file, or append it after the
                    # resume bytes - corrupting the part. Require the exact
                    # 206 + starting offset; anything else is a hard error.
                    if($resp.StatusCode -ne [System.Net.HttpStatusCode]::PartialContent){
                        throw ('Server answered HTTP '+[int]$resp.StatusCode+' for a range request - range download not possible for this server. ')
                    }
                    $crW=[string]$resp.Headers['Content-Range']
                    if($crW -notmatch '^bytes ([0-9]+)-([0-9]+)/([0-9]+)$'){
                        throw ('Unexpected Content-Range answer for range '+($Start+$offset)+': '+$crW)
                    }
                    $crStart=[long]$Matches[1]; $crEnd=[long]$Matches[2]; $crTotal=[long]$Matches[3]
                    $expectedStart=[int64]$Start+[int64]$offset
                    if($crStart -ne $expectedStart){ throw ('Content-Range starts at '+$crStart+' but the part resumes at '+$expectedStart) }
                    if($crEnd -ne [int64]$End){ throw ('Content-Range ends at '+$crEnd+' but the requested end was '+[int64]$End) }
                    if($crTotal -ne [int64]$total0){ throw ('Content-Range total is '+$crTotal+' but the probed total was '+[int64]$total0) }
                    $mode=[System.IO.FileMode]::Create
                    if($offset -gt 0){ $mode=[System.IO.FileMode]::Append }
                    $fs=New-Object System.IO.FileStream($PartPath,$mode,[System.IO.FileAccess]::Write,[System.IO.FileShare]::None,4MB)
                    try {
                        $currentOffset=[int64]$offset
                        $s=$resp.GetResponseStream(); $buf=New-Object byte[] (1MB)
                        while(($n=$s.Read($buf,0,$buf.Length)) -gt 0){
                            if($State['Cancel']){ return }
                            $fs.Write($buf,0,$n)
                            $currentOffset+=[int64]$n
                            [System.Threading.Monitor]::Enter($State)
                            try {
                                $State['Bytes']=[long]$State['Bytes']+$n
                                $State['PartSizes'][[int]$PartIndex]=[long]$currentOffset
                                if($ExternalState){ $ExternalState['PartSizes'][[int]$PartIndex]=[long]$currentOffset }
                            } finally { [System.Threading.Monitor]::Exit($State) }
                        }
                    } finally { $fs.Dispose() }
                } finally { $resp.Close() }
                return
            } catch {
                if($State['Cancel']){ return }
                $retries++
                if($retries -gt 2){ $State['Error']=[string]$_.Exception.Message; return }
                Start-Sleep -Milliseconds 600
            }
        }
    }
    $pool=[System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1,$parts)
    try { $pool.Open() } catch { return $null }
    $jobs=@()
    try {
        $partFiles=@(); $partRanges=@()
        for($i=0;$i -lt $parts;$i++){
            $start=[int64]($i*$span)
            $end=[int64]([Math]::Min($total-1,($i+1)*$span-1))
            if($start -gt $end){ break }
            $partFiles+=$OutFile+'.part'+$i
            $partRanges+=[pscustomobject]@{ S=$start; E=$end }
        }
        $sw=[System.Diagnostics.Stopwatch]::StartNew()
        $lastCb=[DateTime]::MinValue
        # Rolling throughput window. The ETA must reflect current network
        # speed, not the average since a resumed attempt began (which made
        # the displayed rate slowly climb from 15 to 38 MB/s).
        $speedWindowBytes=[long]0
        $speedWindowStart=[datetime]::UtcNow
        $rollingMbps=0.0
        # up to 5 rounds: a failed round keeps the part files on disk and the
        # next round's workers resume each part from its byte offset - only
        # the broken parts re-download, a partially fetched model never
        # restarts from zero (IDM behaviour, requested by the user).
        # seed the progress counter with bytes already on disk (a resume must
        # NOT look like it starts from zero - user complaint behind this file)
        $onDiskStart=[long]0
        for($i=0;$i -lt $parts;$i++){ try { $pf=$OutFile+'.part'+$i; if(Test-Path -LiteralPath $pf -PathType Leaf){ $plen=[long](Get-Item -LiteralPath $pf).Length; $onDiskStart+=$plen; $state['PartSizes'][$i]=$plen } } catch {} }
        $state['Bytes']=$onDiskStart
        $sessionStartBytes=$onDiskStart
        # Seed the throughput window with resumed bytes. Starting it at zero
        # counted the entire resumed file as newly downloaded and produced a
        # nonsensical near-zero ETA on the first sample.
        $speedWindowBytes=$onDiskStart
        $speedWindowStart=[datetime]::UtcNow
        if($ExternalState){
            foreach($pk in $state['PartSizes'].Keys){ $ExternalState['PartSizes'][[int]$pk]=[long]$state['PartSizes'][$pk] }
        }
        $state['Gen']=1  # audit C-7: generation token; round 1 passes Gen=1 so it must be initialized here (null vs 1 would make EVERY first-round worker bail)
        for($round=1;$round -le 5;$round++){
            if($round -gt 1){
                # exact on-disk bytes into the shared counter again
                $onDisk=[long]0
                foreach($f in $partFiles){ try { if(Test-Path -LiteralPath $f -PathType Leaf){ $onDisk+=(Get-Item -LiteralPath $f).Length } } catch {} }
                $state['Bytes']=$onDisk; $state['Error']=''; $state['Cancel']=$false; $state['Gen']=[int]$state['Gen']+1
                Start-Sleep -Milliseconds 400
            }
            $jobs=@()
            for($i=0;$i -lt $partFiles.Count;$i++){
                $ps=[System.Management.Automation.PowerShell]::Create()
                $ps.RunspacePool=$pool
                [void]$ps.AddScript($worker.ToString()).AddParameter('Url',$Url).AddParameter('Start',$partRanges[$i].S).AddParameter('End',$partRanges[$i].E).AddParameter('PartPath',$partFiles[$i]).AddParameter('TimeoutSec',$TimeoutSec).AddParameter('State',$state).AddParameter('Total0',$total).AddParameter('Gen',$round).AddParameter('ConnectionLimit',$parts).AddParameter('PartIndex',$i).AddParameter('ExternalState',$ExternalState)
                $jobs+=[pscustomobject]@{ PS=$ps; Handle=$ps.BeginInvoke() }
            }
            # stalled-connection watchdog: if some part's connection hangs
            # (bytes global counter stops moving for 45 s while jobs are
            # alive), break out to the retry round - the still-running jobs
            # are stopped, and the next round resumes every part from its
            # byte offset. This is the IDM part-recovery behaviour: a dead
            # connection never blocks the other parts or wastes the bytes
            # already on disk.
            $stallLast=[long]$state['Bytes']; $stallAt=[DateTime]::UtcNow
            while($true){
                $running=$false
                # a pooled PowerShell that finished shows 'Completed' - NOT in
                # 'Stopped','Failed' - so the check must be Handle.IsCompleted,
                # otherwise an all-parts-fast download spins in this loop forever.
                foreach($j in $jobs){ if(-not $j.Handle.IsCompleted){ $running=$true } }
                # honour the caller's cancel: flip the shared flag so workers stop
                if($OnProgress){
                    if((( ([DateTime]::UtcNow - $lastCb).TotalMilliseconds) -ge 200) -or (-not $running)){
                        $lastCb=[DateTime]::UtcNow
                        $bytes=[long]$state['Bytes']
                        $nowCb=[datetime]::UtcNow
                        $windowSeconds=($nowCb-$speedWindowStart).TotalSeconds
                        if($windowSeconds -ge 3.0){
                            $windowDelta=[long]$bytes-[long]$speedWindowBytes
                            $instantMbps=($windowDelta/1MB)/$windowSeconds
                            # Heavy smoothing keeps CDN bursts and slow ranges
                            # from making the ETA jump between 9, 6, 3 and 4
                            # minutes every few seconds.
                            if($rollingMbps -le 0){ $rollingMbps=$instantMbps } else { $rollingMbps=(0.80*$rollingMbps)+(0.20*$instantMbps) }
                            $speedWindowBytes=[long]$bytes
                            $speedWindowStart=$nowCb
                        }
                        $mbps=[double]$rollingMbps
                        $wantCancel=$false
                        try { $cbOut=@(& $OnProgress $bytes $total $mbps); $wantCancel=[bool]($cbOut[-1]) } catch { $state['Error']='progress callback: '+$_.Exception.Message }
                        if($wantCancel){ $state['Cancel']=$true }
                    }
                }
                           if($state['Cancel']){
                    $state['Cancel']=$true
                    # v0.3.54: no PS.Stop() here - blocked native reads made it
                    # hang the monitor (user: 'it can't cancel'). Workers see
                    # the flag and unwind between chunks; give them up to 10 s.
                    $cutoff=[DateTime]::UtcNow.AddSeconds(10)
                    while(@($jobs | Where-Object { -not $_.Handle.IsCompleted }).Count -gt 0 -and [DateTime]::UtcNow -lt $cutoff){
                        Start-Sleep -Milliseconds 100
                    }
                    throw 'Download cancelled by user.'
                }
                if($state['Error']){
                    # v0.3.54: no PS.Stop() - see the watchdog note above.
                    $state['Cancel']=$true
                    # not the last round and NOT a hard content error (bad
                    # range / callback): keep the parts and retry them
                    if($round -lt 5 -and $state['Error'] -notlike '*progress callback:*' -and $state['Error'] -notlike '*longer than its range*'){ break }
                    if($state['Error'] -like '*progress callback:*'){ foreach($f in $partFiles){ try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {} }; throw ('Parallel download failed: '+$state['Error']) }
                    break
                }
                if([long]$state['Bytes'] -ne $stallLast){ $stallLast=[long]$state['Bytes']; $stallAt=[DateTime]::UtcNow }
                if([DateTime]::UtcNow - $stallAt -gt [TimeSpan]::FromSeconds(45)){
                    # v0.3.54 fix: PS.Stop() used to fire here and could BLOCK
                    # the monitor thread for the worker's ReadWriteTimeout
                    # (a pipeline stuck in a native socket read cannot unwind
                    # for up to 60 s) - that froze the whole download dialog:
                    # progress stuck at 0 MB, Cancel dead. Now the shared
                    # flag does it: every worker self-exits between chunks.
                    $state['Cancel']=$true
                    $state['Error']='stalled (no progress for 45 s) - retrying the broken parts'
                }
                if(-not $running){ break }
                Start-Sleep -Milliseconds 100
            }
            foreach($j in $jobs){ try { [void]$j.PS.EndInvoke($j.Handle) } catch {}; try { $j.PS.Dispose() } catch {} }
            if(-not $state['Error']){ break }
        }
        if($state['Error']){
            foreach($f in $partFiles){ try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {} }
            throw ('Parallel download failed: '+$state['Error'])
        }
        # Show the post-transfer work in the UI. Hashing and concatenating
        # a multi-GB file can take several seconds; without these phases the
        # dialog looks frozen at 100%.
        if($ExternalState){ try { $ExternalState['Phase']='Assembling model file'; $ExternalState['Bytes']=$total } catch {} }
        # Verify every part's exact byte count BEFORE the big concat. A short
        # or overlapping part must never be hidden by a correct aggregate
        # length (and, without a server digest, could otherwise pass).
        for($i=0;$i -lt $partFiles.Count;$i++){
            $f=$partFiles[$i]
            if(-not (Test-Path -LiteralPath $f -PathType Leaf)){ throw ('Parallel download failed: missing part '+$f) }
            $partLen=[long](Get-Item -LiteralPath $f).Length
            $expectedLen=[long]$partRanges[$i].E-[long]$partRanges[$i].S+1
            if($partLen -ne $expectedLen){ throw ('Parallel download failed: part '+$i+' has '+$partLen+' bytes; expected '+$expectedLen) }
        }
        $fsOut=[System.IO.File]::Create($OutFile)
        try {
            foreach($f in $partFiles){
                $fsIn=[System.IO.File]::OpenRead($f)
                try { $fsIn.CopyTo($fsOut,4MB) } finally { $fsIn.Dispose() }
            }
        } finally { $fsOut.Dispose() }
        $outLen=(Get-Item -LiteralPath $OutFile).Length
        foreach($f in $partFiles){ try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {} }
        if($outLen -ne $total){ try { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue } catch {}; throw ('Parallel download incomplete: got '+$outLen+' of '+$total+' bytes.') }
        # server-side integrity check when the host published a sha256 for
        # this file (HuggingFace X-Linked-ETag): the wrong hash means a
        # corrupt or race-modified download - never hand it to the engine.
        # (user: '24 GB is a lot of waste if just one comma is missing'): a
        # whole-file sha256 cannot say WHICH part is bad, so the honest fix
        # is a fresh download - done AUTOMATICALLY here once, without asking,
        # using this same parallel path with the round counter reset. The
        # first attempt's parts are deleted (their bytes are suspect), so the
        # retry cannot 'resume' the very bytes that failed the check. A
        # second integrity failure is reported honestly instead of looping.
        if($shaExpected){
            if($ExternalState){ try { $ExternalState['Phase']='Verifying SHA-256, please wait...' } catch {} }
            $hash=(Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
            if($hash -ne $shaExpected){
                if($SgRetryDepth -ge 1){ throw ('Download integrity check failed for '+[System.IO.Path]::GetFileName($OutFile)+' (sha256 mismatch, retried once) - the file was deleted. Check the drive/disk for errors (e.g. chkdsk), then try again.') }
                foreach($f in $partFiles){ try { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } catch {} }
                try { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue } catch {}
                if($OnProgress){ try { [void](@(& $OnProgress 0 $total 0)[-1]) } catch {} }
                return Save-SgWebFileParallel $Url $OutFile $TimeoutSec $OnProgress ($SgRetryDepth+1) $ExternalState
            }
        }
        return 'parallel'
    } finally {
        foreach($j in $jobs){ try { $j.PS.Dispose() } catch {} }
        try { $pool.Close() } catch {}
    }
}
function Save-SgWebFile([string]$Url,[string]$OutFile,[int]$TimeoutSec,[scriptblock]$OnProgress=$null,[switch]$SgNoUiPump,[hashtable]$ExternalState=$null) {
    # v0.3.54: try the parallel path first (automatic; only for range-capable
    # servers and files >= 32 MB, see Save-SgWebFileParallel). Anything else
    # - the probe failing, the server refusing ranges, small files - returns
    # $null here and the single-stream path below runs exactly as before.
    try { $parR=Save-SgWebFileParallel $Url $OutFile $TimeoutSec $OnProgress 0 $ExternalState } catch { throw }
    if($parR){ return $parR }
    # v0.3.54 audit C-4/5: the fallback transports below had NO integrity
    # check. Fetch the HF digest once (1-byte probe) so every completed
    # fallback download gets the same sha256 verification as the parallel path.
    $ssSha=Get-SgRemoteSha256 $Url $TimeoutSec
    # v0.3.45: chunked streaming download (4 MB chunks since v0.3.50, with a
    # ~200 ms throttle on the UI callback so DoEvents no longer pumps the
    # whole message queue after every chunk - that made downloads look
    # chunky). The optional $OnProgress callback receives
    # (bytes,total,mbps); returning $true from it aborts with 'Download
    # cancelled by user.'. UI callers use it to update a bar/ETA and honour
    # a Cancel button, so even multi-hundred-MB downloads stay responsive.
    for($att=1;$att -le 2;$att++){
        $aborted=$false; $cbErr=$false
        try {
            [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
            $req=[System.Net.HttpWebRequest]::Create($Url)
            $req.Method='GET'; $req.Timeout=$TimeoutSec*1000; $req.ReadWriteTimeout=$TimeoutSec*1000; $req.UserAgent='Sootglass-Studio'; $req.AllowAutoRedirect=$true
            # v0.3.54 audit C-8/9: RESUME - if the stable temp already holds bytes,
            # range from there and APPEND instead of truncating. A server that
            # ignores the range answers 200 with the WHOLE body; detect that and
            # restart the temp cleanly rather than appending a second full copy.
            $ssResume=0L
            try { if(Test-Path -LiteralPath $OutFile -PathType Leaf){ $ssResume=[long](Get-Item -LiteralPath $OutFile).Length } } catch {}
            if($ssResume -gt 0){ $req.AddRange([int64]$ssResume,[int64]-1) }
            $resp=$req.GetResponse()
            try {
                $total=[long]$resp.ContentLength; if($total -lt 0){ $total=0 }
                $wasResumed=$false
                if($ssResume -gt 0 -and $resp.StatusCode -eq [System.Net.HttpStatusCode]::PartialContent){
                    $wasResumed=$true
                    $total=$total+$ssResume
                } elseif($ssResume -gt 0){
                    # server ignored the range (200 = whole body): restart the temp cleanly instead of appending a second full copy
                    $ssResume=0L
                }
                $sw=[System.Diagnostics.Stopwatch]::StartNew()
                $fsMode=[System.IO.FileMode]::Create; if($wasResumed){ $fsMode=[System.IO.FileMode]::Append }
                $fs=New-Object System.IO.FileStream($OutFile,$fsMode,[System.IO.FileAccess]::Write,[System.IO.FileShare]::None,4MB)
                try {
                    $s=$resp.GetResponseStream()
                    # v0.3.50 (user: 'downloading is not very fluid - chunk,
                    # pause, resume'): the UI callback (status text + DoEvents)
                    # ran after EVERY 1 MB chunk, pumping the whole message
                    # queue ~10x per second - each pump repaints the window
                    # (marquee bar, tooltips) and the read loop visibly
                    # stalls. 4 MB buffer + a ~200 ms throttle: at most ~5
                    # status updates per second, Cancel is still checked on
                    # the same schedule, and the network read never waits.
                    $buf=New-Object byte[] (4MB)
                    $read=[long]$ssResume
                    $lastCb=[DateTime]::MinValue
                    while(($n=$s.Read($buf,0,$buf.Length)) -gt 0){
                        $fs.Write($buf,0,$n); $read+=$n
                        if($OnProgress){
                            if((( ([DateTime]::UtcNow - $lastCb).TotalMilliseconds) -ge 200) -or ($total -gt 0 -and $read -ge $total)){
                                $lastCb=[DateTime]::UtcNow
                                $mbps=0.0
                                if($sw.Elapsed.TotalSeconds -gt 0.5){ $mbps=($read/1MB)/$sw.Elapsed.TotalSeconds }
                                try { $cbOut=@(& $OnProgress $read $total $mbps); if([bool]($cbOut[-1])){ $aborted=$true; break } }
                                catch { $cbErr=$true; throw }
                            }
                        }
                    }
                } finally { $fs.Dispose() }
            } finally { $resp.Close() }
            if($aborted){ throw 'Download cancelled by user.' }
            # v0.3.45 (fix): a stream that ended before ContentLength is a
            # truncated download - never report it as complete.
            $outLen=0L
            try { if(Test-Path -LiteralPath $OutFile -PathType Leaf){ $outLen=(Get-Item -LiteralPath $OutFile).Length } } catch {}
            if($total -gt 0 -and $outLen -gt 0 -and $outLen -lt $total){ throw ('Download incomplete: got '+$outLen+' of '+$total+' bytes. The partial file is kept and the next attempt resumes from it.') }
            if((Test-Path -LiteralPath $OutFile -PathType Leaf) -and (Get-Item -LiteralPath $OutFile).Length -gt 0){
                if($ssSha -and -not (Test-SgFileSha256 $OutFile $ssSha)){ Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue; throw ('sha256 mismatch in the single-stream download - the file was deleted so the retry starts fresh. Expected '+$ssSha) }
                return 'iwr'
            }
        } catch {
            # A callback exception is NOT a network failure - retrying the
            # download would hide the real cause. Only genuine transport
            # errors get the retry; 'cancelled by user' rethrows either way.
            if($cbErr -and $_.Exception.Message -notlike '*cancelled by user*'){ throw }  # audit C-8: keep the partial temp for resume
            if($_.Exception.Message -like '*cancelled by user*'){ throw }  # audit C-8: keep the partial temp for resume
            Start-Sleep -Milliseconds 800
        }
        # v0.3.54 (audit D-2, MiMo HIGH): NO unconditional wipe here - it deleted the
        # partial temp after every transport error, so attempt 2 and curl -C - always
        # started from zero. Transport errors keep the temp; the next attempt ranges
        # from its size. (Explicit deletes remain: sha mismatch, progress-callback error,
        # and the truncation throw above.)
    }
    $curlExe=(Get-Command curl.exe -ErrorAction SilentlyContinue).Source
    if($curlExe){
        # v0.3.45: run curl as a polled process so the caller's Cancel button
        # stays live here too (the plain '& curl' call was unkillable for the
        # whole --max-time window).
        $psi=New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName=$curlExe; $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
        $quotedOut='"'+$OutFile.Replace('"','\"')+'"'
        $quotedUrl='"'+$Url.Replace('"','\"')+'"'
        # v0.3.54 audit C-8/9: curl resumes from an existing temp with -C -.
        $curlResume=''
        try { if(Test-Path -LiteralPath $OutFile -PathType Leaf){ $curlResume=' -C -' } } catch {}
        $psi.Arguments='-sL'+$curlResume+' --fail --show-error --max-time '+$TimeoutSec+' -o '+$quotedOut+' '+$quotedUrl
        $curlP=New-Object System.Diagnostics.Process
        $curlP.StartInfo=$psi
        if($curlP.Start()){
            while(-not $curlP.WaitForExit(200)){
                if($OnProgress -and (@(& $OnProgress 0 0 0))[-1]){
                    try { $curlP.Kill() } catch {}
                    try { $curlP.WaitForExit(3000) } catch {}
                    try { $curlP.Dispose() } catch {}
                    throw 'Download cancelled by user.'  # audit C-8: keep the partial temp for resume
                }
                if(-not $SgNoUiPump){ [System.Windows.Forms.Application]::DoEvents() }
            }
            # v0.3.45 (fix): a non-zero curl exit (timeout, partial transfer,
            # killed stream) means the file may be truncated - never report it
            # as success. (Matches the LoRA and model downloader workers.)
            $curlExitS=$curlP.ExitCode
            try { $curlP.Dispose() } catch {}
            if($curlExitS -eq 0 -and (Test-Path -LiteralPath $OutFile -PathType Leaf) -and (Get-Item -LiteralPath $OutFile).Length -gt 0){
                if($ssSha -and -not (Test-SgFileSha256 $OutFile $ssSha)){ Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue; throw ('sha256 mismatch in the curl download - the file was deleted so the retry starts fresh. Expected '+$ssSha) }
                return 'curl'
            }
        }
    }
    throw ('Download failed after retries: '+$Url)
}

# v0.3.46: the engine's rolling releases ('master-1148-58d1126') are published
# with an EMPTY release body, so the Update engine dialog could only say
# '(No release notes were published for this build.)' for every one of them -
# the user was left with no idea what the update actually brought. These
# helpers read the GitHub COMPARE api between the INSTALLED commit and the
# selected release and turn it into a readable list: new features, fixes,
# performance work, and which engine files were added or removed.
$script:SgEngineChangeCache=@{}
function Get-SgEngineCommitFromTag([string]$Tag){
    if([string]::IsNullOrWhiteSpace($Tag)){ return '' }
    $parts=([string]$Tag) -split '-'
    for($i=$parts.Count-1;$i -ge 0;$i--){
        if($parts[$i] -match '^[0-9a-f]{7,40}$'){ return $parts[$i] }
    }
    return ''
}
function Get-SgEngineChangeSummary([string]$FromCommit,[string]$ToCommit,[string]$Intro,[string]$Header,[string]$FromLabel,[string]$ToLabel){
    if([string]::IsNullOrWhiteSpace($FromCommit) -or [string]::IsNullOrWhiteSpace($ToCommit)){ return '' }
    if([string]::IsNullOrWhiteSpace($FromLabel)){ $FromLabel=$FromCommit }
    if([string]::IsNullOrWhiteSpace($ToLabel)){ $ToLabel=$ToCommit }
    if([string]::IsNullOrWhiteSpace($Intro)){ $Intro=('New since your installed engine ('+$FromLabel+' -> '+$ToLabel+')') }
    if([string]::IsNullOrWhiteSpace($Header)){ $Header='WHAT CHANGED IN THIS ENGINE BUILD' }
    $key=$FromCommit+'..'+$ToCommit
    if($script:SgEngineChangeCache.ContainsKey($key)){ return [string]$script:SgEngineChangeCache[$key] }
    $text=''
    try{
        [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
        $uri='https://api.github.com/repos/leejet/stable-diffusion.cpp/compare/'+[uri]::EscapeDataString($FromCommit)+'...'+[uri]::EscapeDataString($ToCommit)
        $cmp=Invoke-RestMethod -Uri $uri -Method Get -Headers @{Accept='application/vnd.github+json';'User-Agent'='Sootglass-Studio'} -TimeoutSec 15
        $feat=@(); $fix=@(); $perf=@(); $other=@()
        foreach($c in @($cmp.commits)){
            $line=([string]$c.commit.message -split "`n")[0].Trim()
            if(-not $line){ continue }
            if($line -match '^feat'){ $feat+=$line }
            elseif($line -match '^fix'){ $fix+=$line }
            elseif($line -match '^perf'){ $perf+=$line }
            else { $other+=$line }
        }
        $sb=New-Object System.Text.StringBuilder
        $ahead=[int]$cmp.ahead_by; $behind=[int]$cmp.behind_by
        if($ahead -eq 0 -and $behind -eq 0){
            [void]$sb.Append('This is the build you already have installed - nothing newer in it.')
        } elseif($ahead -eq 0 -and $behind -gt 0){
            [void]$sb.Append(('The engine you have installed is NEWER than this release ('+$behind+' change(s) ahead).'+"`r`n"+'Pick the newest release in the list to see what you gained.'))
        } else {
            [void]$sb.Append(($Header+"`r`n"+($Intro+': '+$ahead+' commit(s).')))
            [void]$sb.Append("`r`nThe list below is the engine's own commit log - the same text you can read on GitHub.")
            $groups=@(
                @('NEW FEATURES',$feat),
                @('FIXES',$fix),
                @('PERFORMANCE',$perf),
                @('OTHER CHANGES',$other)
            )
            foreach($grp in $groups){
                $name=[string]$grp[0]; $items=@($grp[1])
                if($items.Count -eq 0){ continue }
                [void]$sb.Append("`r`n"+$name+' ('+$items.Count+')')
                foreach($it in $items){ [void]$sb.Append("`r`n  - "+$it) }
            }
            # What was ADDED and REMOVED in the engine itself. The raw file
            # names are source paths - noise for the user - so only the
            # counts are shown, plus the fact that the whole engine package
            # is swapped in one step (nothing to reinstall by hand).
            $added=0; $removed=0; $modCount=0
            foreach($f in @($cmp.files)){
                if($f.status -eq 'added'){ $added++ }
                elseif($f.status -eq 'removed'){ $removed++ }
                elseif($f.status -eq 'modified'){ $modCount++ }
            }
            if(@($cmp.files).Count -gt 0){
                [void]$sb.Append("`r`n`r`nENGINE FILES TOUCHED: "+@($cmp.files).Count+' ('+$added+' new, '+$removed+' removed, '+$modCount+' updated).')
                [void]$sb.Append("`r`nThe whole engine package - sd-cli.exe and the libraries in bin\ - is replaced in"+"`r`n"+'one step, so nothing has to be reinstalled by hand.')
            }
        }
        $text=$sb.ToString()
    } catch {
        $text=''
    }
    $script:SgEngineChangeCache[$key]=$text
    return $text
}

function Install-SgEngineVariantPackage {
    # v0.3.56: update ONE side-by-side engine copy (CPU or Vulkan) without
    # replacing the active engine in bin. The old folder is backed up, the
    # downloaded package is digest-verified, and the new folder is tested
    # before the old one is discarded. No settings or backend selection are
    # touched by this path.
    param(
        $Asset,
        [string]$VariantKey,
        [string]$TargetDir,
        $StatusLabel,
        $Log
    )
    $ErrorActionPreference='Stop'
    if($null -eq $Asset -or [string]::IsNullOrWhiteSpace([string]$Asset.browser_download_url)){ throw ('The selected release has no '+$VariantKey+' package.') }
    if(@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue).Count -gt 0){ throw 'sd-cli or sd-server is currently running. Wait for it to finish before updating an engine copy.' }
    $stamp=Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $tempRoot=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Engine-Variant-'+$stamp)
    $zipPath=Join-Path $tempRoot ($VariantKey+'.zip')
    $stageDir=Join-Path $tempRoot 'stage'
    $oldTarget=''
    $backupZip=''
    try {
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
        if($StatusLabel){ $StatusLabel.Text=('Downloading the '+$VariantKey.ToUpperInvariant()+' engine copy ('+[math]::Round([double]$Asset.size/1MB)+' MB)...'); [System.Windows.Forms.Application]::DoEvents() }
        $statusBase=('Downloading the '+$VariantKey.ToUpperInvariant()+' engine copy')
        [void](Save-SgWebFile ([string]$Asset.browser_download_url) $zipPath 3600 {
            param($bytesR,$totalR,$mbpsR)
            $etaR=''; if($mbpsR -gt 0.01 -and $totalR -gt 0){ $etaR=' - about '+(Format-SgEta ((($totalR-$bytesR)/1MB)/$mbpsR))+' left' }
            if($StatusLabel){ $StatusLabel.Text=($statusBase+': '+[math]::Round($bytesR/1MB,1)+' MB'+$(if($totalR -gt 0){' of '+[math]::Round($totalR/1MB,0)+' MB'})+$etaR); [System.Windows.Forms.Application]::DoEvents() }
            return $false
        })
        if(-not (Test-Path -LiteralPath $zipPath -PathType Leaf) -or (Get-Item -LiteralPath $zipPath).Length -le 0){ throw 'The engine download did not produce a file. Nothing has been changed.' }
        Test-SgZipDigest $zipPath $Asset -RequireDigest
        if($StatusLabel){ $StatusLabel.Text=('Verifying and unpacking the '+$VariantKey.ToUpperInvariant()+' engine copy...'); [System.Windows.Forms.Application]::DoEvents() }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath,$stageDir)
        $zipReader=[System.IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            $relEntry=@($zipReader.Entries | Where-Object { [string]$_.FullName -match '(^|/)sd-cli\.exe$' } | Select-Object -First 1)
        } finally { $zipReader.Dispose() }
        $sourceDir=$stageDir
        if($relEntry.Count -gt 0){
            $entryDir=[System.IO.Path]::GetDirectoryName([string]$relEntry[0].FullName)
            if(-not [string]::IsNullOrWhiteSpace($entryDir)){ $sourceDir=Join-Path $stageDir ($entryDir -replace '/','\') }
        }
        if(-not (Test-Path -LiteralPath (Join-Path $sourceDir 'sd-cli.exe') -PathType Leaf)){ throw ('The '+$VariantKey+' package does not contain sd-cli.exe. Nothing has been changed.') }

        $parent=[System.IO.Path]::GetDirectoryName($TargetDir)
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        if(Test-Path -LiteralPath $TargetDir -PathType Container){
            $backupZip=Join-Path $parent ('engine-backup-'+$VariantKey+'-'+$stamp+'.zip')
            $archive=[System.IO.Compression.ZipFile]::Open($backupZip,[System.IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach($oldFile in @(Get-ChildItem -LiteralPath $TargetDir -File -ErrorAction SilentlyContinue)){
                    $entry=$archive.CreateEntry($oldFile.Name,[System.IO.Compression.CompressionLevel]::Fastest)
                    $es=$entry.Open()
                    try { $fs=[System.IO.File]::OpenRead($oldFile.FullName); try { $fs.CopyTo($es) } finally { $fs.Dispose() } } finally { $es.Dispose() }
                }
            } finally { $archive.Dispose() }
            $oldTarget=Join-Path $parent ($VariantKey+'.old-'+$stamp)
            Move-Item -LiteralPath $TargetDir -Destination $oldTarget -Force
        }
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
        foreach($src in @(Get-ChildItem -LiteralPath $sourceDir -File)){
            Copy-Item -LiteralPath $src.FullName -Destination (Join-Path $TargetDir $src.Name) -Force
        }
        if($StatusLabel){ $StatusLabel.Text=('Checking the updated '+$VariantKey.ToUpperInvariant()+' engine copy...'); [System.Windows.Forms.Application]::DoEvents() }
        $version=Get-SgEngineVersionOutput (Join-Path $TargetDir 'sd-cli.exe')
        if([string]::IsNullOrWhiteSpace($version)){ throw ('The updated '+$VariantKey+' engine did not start. The previous copy will be restored.') }
        if($oldTarget -and (Test-Path -LiteralPath $oldTarget -PathType Container)){ Remove-Item -LiteralPath $oldTarget -Recurse -Force -ErrorAction SilentlyContinue }
        if($Log){ [void]$Log.Add(('Updated the '+$VariantKey+' engine copy in '+$TargetDir+': '+$version)); if($backupZip){ [void]$Log.Add(('Backup of the previous '+$VariantKey+' copy: '+$backupZip)) } }
        return [pscustomobject]@{ Ok=$true; Version=$version; Backup=$backupZip }
    } catch {
        $err=$_.Exception.Message
        try {
            if(Test-Path -LiteralPath $TargetDir -PathType Container){ Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue }
            if($oldTarget -and (Test-Path -LiteralPath $oldTarget -PathType Container)){ Move-Item -LiteralPath $oldTarget -Destination $TargetDir -Force }
        } catch { $err=$err+' The automatic restore also failed: '+$_.Exception.Message }
        if($Log){ [void]$Log.Add(('ERROR updating the '+$VariantKey+' engine copy: '+$err)) }
        throw $err
    } finally {
        try { if(Test-Path -LiteralPath $tempRoot -PathType Container){ Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue } } catch {}
    }
}

function Show-SgEngineUpdateDialog([System.Windows.Forms.Form]$Owner=$null,[string]$Preselect='') {
    # UPDATING THE ENGINE (sd-cli core files) - deliberately separate from the
    # 'Update Sootglass...' header button: Sootglass is only the GUI, while sd-cli.exe
    # and its libraries in the bin folder are the engine that renders images.
    # This dialog updates those engine files from the official
    # stable-diffusion.cpp releases and shows the published changelogs.
    # Models, outputs, config and the Sootglass application files are never touched.
    if ($null -ne $script:GenState -and $script:GenState.IsRunning) {
        [System.Windows.Forms.MessageBox]::Show($Owner,'A generation is running. Wait for it to finish (or cancel it) before updating the engine files.','Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        return
    }
    $enginePath=Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)
    if(-not (Test-Path -LiteralPath $enginePath -PathType Leaf)){
        # v0.3.2: a missing engine must NOT block the update dialog - that is
        # exactly when the user needs it (chicken-and-egg: the dialog used to
        # demand sd-cli.exe before it would download one). Fall back to the
        # default bin folder so the fresh engine installs there.
        $enginePath=Join-Path $script:AppRoot 'bin\sd-cli.exe'
    }
    $engineBin=[System.IO.Path]::GetDirectoryName($enginePath)
    $installedCommit=Get-SgEngineCommit $enginePath
    $stamp=Get-Date -Format 'yyyyMMdd_HHmmss'
    $log=New-Object System.Collections.ArrayList
    [void]$log.Add(('Engine update started '+(Get-Date -Format 'u')))
    [void]$log.Add(('Engine path: '+$enginePath))
    [void]$log.Add(('Installed build: '+$(if($installedCommit){$installedCommit}else{'unknown'})))
    # v0.3.5 BUGFIX: PowerShell 5.1's .NET HTTP stack intermittently receives
    # HTTP 504 from the GitHub API (legacy TLS/HTTP2 negotiation), while the
    # bundled curl.exe gets through. Try Invoke-RestMethod twice, then fall
    # back to curl.exe before declaring the feed unreadable.
    $rawReleases=$null
    foreach($att in @(1,2)){
        try {
            [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
            $releaseHeaders=@{Accept='application/vnd.github+json';'User-Agent'='Sootglass-Studio'}
            # v0.3.56: an optional token avoids GitHub's anonymous per-IP rate
            # limit. It is sent only to api.github.com and is never logged.
            if(-not [string]::IsNullOrWhiteSpace([string]$env:GITHUB_TOKEN)){ $releaseHeaders['Authorization']='Bearer '+[string]$env:GITHUB_TOKEN }
            $rawReleases=Invoke-RestMethod -Uri 'https://api.github.com/repos/leejet/stable-diffusion.cpp/releases?per_page=10' -Method Get -Headers $releaseHeaders -TimeoutSec 15
            [void]$log.Add(('Release feed read via Invoke-RestMethod (attempt '+$att+')'))
            break
        } catch {
            $feedStatus=''
            try { if($_.Exception.Response){ $feedStatus=' (HTTP '+[int]$_.Exception.Response.StatusCode+' - '+$_.Exception.Response.StatusDescription+')' } } catch {}
            if($feedStatus -match '403'){ $feedStatus+=' - GitHub rate limit API likely hit; wait up to an hour before retrying, or set a GITHUB_TOKEN' }
            [void]$log.Add(('Release feed attempt '+$att+' failed: '+$_.Exception.Message+$feedStatus))
            $rawReleases=$null
            Start-Sleep -Milliseconds 500
        }
    }
    if($null -eq $rawReleases){
        try {
            $curlExe=(Get-Command curl.exe -ErrorAction SilentlyContinue).Source
            if($curlExe){
                $curlArgs=@('-s','-w','HTTP:%{http_code}','--max-time','25','-H','Accept: application/vnd.github+json','-H','User-Agent: Sootglass-Studio')
                if(-not [string]::IsNullOrWhiteSpace([string]$env:GITHUB_TOKEN)){ $curlArgs+=@('-H','Authorization: Bearer '+[string]$env:GITHUB_TOKEN) }
                $curlArgs+='https://api.github.com/repos/leejet/stable-diffusion.cpp/releases?per_page=10'
                $curlOut=& $curlExe @curlArgs
                # -w appends a HTTP:<code> summary line AFTER the JSON body,
                # strip it before ConvertFrom-Json but keep it for diagnostics.
                if($curlOut){
                    $feedHttpSummary=''
                    if(([string]$curlOut[-1]) -match '^HTTP:(\d+)$'){ $feedHttpSummary=$Matches[1]; $curlOut=@($curlOut | Select-Object -First ([Math]::Max(0,$curlOut.Count-1))) }
                    [void]$log.Add(('curl.exe reports HTTP '+$(if($feedHttpSummary){$feedHttpSummary}else{'?'})))
                    $rawReleases=($curlOut -join "`n") | ConvertFrom-Json
                    [void]$log.Add('Release feed read via curl.exe fallback')
                }
            }
        } catch { [void]$log.Add(('curl.exe fallback failed: '+$_.Exception.Message)) }
    }
    $releases=@($rawReleases)
    # Windows PowerShell 5.1 can deliver a JSON array as one nested array
    # object; unwrap it so $releases holds one PSCustomObject per release.
    if($releases.Count -ge 1 -and $releases[0] -isnot [pscustomobject] -and $releases[0] -is [System.Collections.IEnumerable]){
        $releases=@($releases[0] | ForEach-Object { $_ })
    }
    $releases=@($releases | Where-Object { $_.PSObject.Properties['tag_name'] })
    if($releases.Count -eq 0){
        $feedHttp=''
        try { $c403=[string]([bool]($script:FeedLastHttp -eq 403)) } catch {}
        $feedReason='offline or blocked'
        try {
            if($curlOut -and ([string]$curlOut[-1]) -match 'HTTP:(\d+)'){ $feedReason='HTTP '+$Matches[1]; if($Matches[1] -eq '403'){ $feedReason+=' (GitHub rate limit - anonymous clients are limited to 60 requests/hour per IP; wait for the hour window or configure a GITHUB_TOKEN and retry)' } }
        } catch {}
        [void]$log.Add(('ERROR: the release feed could not be read ('+$feedReason+')'))
        try { $logDir=Join-Path $script:AppRoot 'logs'; if(-not(Test-Path -LiteralPath $logDir)){New-Item -ItemType Directory -Path $logDir -Force|Out-Null}; ($log -join "`r`n") | Set-Content -LiteralPath (Join-Path $logDir ('engine-update-'+$stamp+'.txt')) -Encoding UTF8 } catch {}
        $answer=[System.Windows.Forms.MessageBox]::Show($Owner,"Sootglass could not read the engine release feed (offline or blocked?).`r`n`r`nOpen the releases page to check and download manually?`r`nChoose No to open the backup-restore dialog instead (works offline).",'Engine update',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
        if($answer -eq [System.Windows.Forms.DialogResult]::Yes){ try { Start-Process 'https://github.com/leejet/stable-diffusion.cpp/releases' } catch {} } else { Show-SgEngineBackupRestore $Owner $enginePath $engineBin $log $stamp }
        return
    }
    $latest=$releases[0]
    $latestTag=[string]$latest.tag_name
    [void]$log.Add(('Latest release: '+$latestTag))
    $upToDate=($installedCommit -ne '' -and $latestTag -match [regex]::Escape($installedCommit))
    if($upToDate){ [void]$log.Add('The installed engine matches the latest release (up to date) - the dialog also offers changelogs and backup restore') }
    # Check the model sources at the same time (metadata only - no multi-GB
    # downloads): remote LFS size vs local file size per known source.
    $modelInfos=@(Get-SgModelUpdateInfo)
    $script:SgDlgModels=@($modelInfos | Where-Object { $_.Status -eq 'update available' -or $_.Status -eq 'not installed' })
    $modelFailed=@($modelInfos | Where-Object { $_.Status -eq 'check failed' -or $_.Status -eq 'no matching file at the source' })
    [void]$log.Add(('Model check: '+$modelInfos.Count+' known sources, '+$script:SgDlgModels.Count+' need attention'))
    foreach($mi in $modelInfos){ [void]$log.Add(('Model '+$mi.Name+': '+$mi.Status)) }
    # The download speed for the time estimate, from the CACHE only.
    # v0.2.3: this used to MEASURE the speed (a 6 MB download) as soon as
    # the dialog opened - even when the user only wanted to LOOK and closed
    # the dialog again. The real probe now runs only just before a download
    # is actually confirmed.
    $measuredSpeed=Get-SgCachedDownloadSpeed
    if($measuredSpeed -gt 0){ [void]$log.Add(('Measured download speed: '+[math]::Round($measuredSpeed,1)+' MB/s')) } else { [void]$log.Add('Download speed could not be measured') }

    # Dialog: release list + changelog reader + variant selection + installer.
    $g=New-Object System.Windows.Forms.Form
    $g.Text='Update engine (sd-cli core files)'
    # v0.3.13: widened 730 -> 800 - at 150% DPI the extra-variant checkbox row
    # ('CUDA 12 (NVIDIA)', 'Vulkan (any GPU)', 'CPU only') overflowed the old
    # client width and the last box was cut off at the right edge.
    # v0.3.50: WIDTH-RESIZABLE (user: 'can't resize, and look big'). The height
    # is locked via MaximumSize (the stacked layout has no vertical reflow),
    # but the width can be pulled wider - the resize handler below stretches
    # the full-width controls and moves the right-hand column along.
    # NOTE: MaximumSize width 0 does NOT mean 'unbounded' in WinForms - it
    # means ZERO (the dialog opened ~20 px wide, live-reproduced). Use a huge
    # width instead to lock only the height.
    $g.Size=New-Object System.Drawing.Size(800,768); $g.MinimumSize=New-Object System.Drawing.Size(770,748); $g.MaximumSize=New-Object System.Drawing.Size(16384,768); $g.StartPosition='CenterParent'; $g.FormBorderStyle='Sizable'; $g.MaximizeBox=$false
    $g.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
    $cText=[System.Drawing.Color]::FromArgb(230,236,245); $cMuted=[System.Drawing.Color]::FromArgb(145,161,185)
    $ttl=New-Object System.Windows.Forms.Label; $ttl.Text='UPDATE ENGINE  -  sd-cli core files'; $ttl.Font=New-Object System.Drawing.Font('Segoe UI Semibold',13,[System.Drawing.FontStyle]::Bold); $ttl.AutoSize=$true; $ttl.Location=New-Object System.Drawing.Point(12,10); $g.Controls.Add($ttl)
    $sub=New-Object System.Windows.Forms.Label; $sub.Text="Sootglass is the GUI - sd-cli.exe and its libraries are the engine that renders the images. This dialog updates only those engine files; the Sootglass app, models, prompts, outputs and settings are never touched."; $sub.Location=New-Object System.Drawing.Point(12,40); $sub.Size=New-Object System.Drawing.Size(690,44); $sub.ForeColor=$cMuted; $g.Controls.Add($sub)
    # v0.3.46: ONE name per build. Every commit is mapped to the release
    # tag it was published under (master-1148-58d1126), so the installed
    # engine, the release list and the local rollback targets all name the
    # same build the same way.
    $tagMap=@{}
    foreach($rel0 in $releases){
        $rc0=[string](Get-SgEngineCommitFromTag ([string]$rel0.tag_name))
        if($rc0){ $tagMap[$rc0.ToLowerInvariant()]=[string]$rel0.tag_name }
    }
    $installedTag=Get-SgEngineTagForCommit $installedCommit $tagMap
    if(-not $installedTag){
        # The installed build is older than the release list - read the last
        # 100 release names once so it can be named the same way.
        $apiMap=Get-SgEngineTagMap
        foreach($k0 in @($apiMap.Keys)){ if(-not $tagMap.ContainsKey($k0)){ $tagMap[$k0]=[string]$apiMap[$k0] } }
        $installedTag=Get-SgEngineTagForCommit $installedCommit $tagMap
    }
    if(-not $installedTag){ $installedTag=Get-SgInstalledBuildTag $engineBin $installedCommit }
    $installedText=$(if($installedTag){$installedTag}elseif($installedCommit){[string]$installedCommit}else{'version could not be read'})
    $verPanel=New-Object System.Windows.Forms.Panel; $verPanel.Location=New-Object System.Drawing.Point(12,88); $verPanel.Size=New-Object System.Drawing.Size(690,46); $verPanel.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $g.Controls.Add($verPanel)
    $vin=New-Object System.Windows.Forms.Label; $vin.Text='INSTALLED'; $vin.Location=New-Object System.Drawing.Point(10,4); $vin.Size=New-Object System.Drawing.Size(340,15); $vin.Font=New-Object System.Drawing.Font('Segoe UI',8); $vin.ForeColor=[System.Drawing.Color]::FromArgb(110,124,148); $verPanel.Controls.Add($vin)
    $vinv=New-Object System.Windows.Forms.Label; $vinv.Text=$installedText; $vinv.Location=New-Object System.Drawing.Point(10,20); $vinv.Size=New-Object System.Drawing.Size(340,20); $vinv.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $verPanel.Controls.Add($vinv)
    $vla=New-Object System.Windows.Forms.Label; $vla.Text='LATEST RELEASE'; $vla.Location=New-Object System.Drawing.Point(370,4); $vla.Size=New-Object System.Drawing.Size(310,15); $vla.Font=New-Object System.Drawing.Font('Segoe UI',8); $vla.ForeColor=[System.Drawing.Color]::FromArgb(110,124,148); $verPanel.Controls.Add($vla)
    $vlav=New-Object System.Windows.Forms.Label; $vlav.Text=($(if($upToDate){$latestTag+'   -  UP TO DATE'}else{$latestTag})); $vlav.Location=New-Object System.Drawing.Point(370,20); $vlav.Size=New-Object System.Drawing.Size(310,20); $vlav.ForeColor=($(if($upToDate){[System.Drawing.Color]::FromArgb(125,205,164)}else{[System.Drawing.Color]::FromArgb(125,205,164)})); if(-not $upToDate){$vlav.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245)}; $verPanel.Controls.Add($vlav)
    $listLabel=New-Object System.Windows.Forms.Label; $listLabel.Text='RECENT RELEASES - newest first (select one)'; $listLabel.Location=New-Object System.Drawing.Point(12,140); $listLabel.Size=New-Object System.Drawing.Size(330,20); $listLabel.ForeColor=$cMuted; $g.Controls.Add($listLabel)
    $releaseList=New-Object System.Windows.Forms.ListBox; $releaseList.Location=New-Object System.Drawing.Point(12,162); $releaseList.Size=New-Object System.Drawing.Size(330,176); $releaseList.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $releaseList.ForeColor=$cText; $releaseList.BorderStyle='FixedSingle'; $g.Controls.Add($releaseList)
    $notesLabel=New-Object System.Windows.Forms.Label; $notesLabel.Text='RELEASE NOTES / CHANGELOG'; $notesLabel.Location=New-Object System.Drawing.Point(356,140); $notesLabel.Size=New-Object System.Drawing.Size(330,20); $notesLabel.ForeColor=$cMuted; $g.Controls.Add($notesLabel)
    $notes=New-Object System.Windows.Forms.TextBox; $notes.Multiline=$true; $notes.ReadOnly=$true; $notes.ScrollBars='Vertical'; $notes.WordWrap=$true; $notes.TabStop=$false; $notes.Location=New-Object System.Drawing.Point(356,162); $notes.Size=New-Object System.Drawing.Size(346,176); $notes.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $notes.ForeColor=$cText; $notes.BorderStyle='FixedSingle'; $notes.Font=New-Object System.Drawing.Font('Consolas',8); $g.Controls.Add($notes)
    # v0.3.46: mark the releases whose engine files are stored on this
    # computer (engines\cache-<commit>.zip): the installed one, and every
    # previous build that can be installed again - or rolled back to -
    # without any download. GitHub only lists the last 10 releases, so the
    # local copies that already fell out of that list are added as their
    # own entries (they are the rollback targets).
    $localCaches=@{}
    try { $localCaches=Get-SgLocalEngineCaches $engineBin } catch { $localCaches=@{} }
    $listEntries=New-Object System.Collections.ArrayList
    $listedSha=@{}
    foreach($rel in $releases){
        $rc0=[string](Get-SgEngineCommitFromTag ([string]$rel.tag_name))
        if($rc0){ $listedSha[$rc0.ToLowerInvariant()]=$true }
    }
    $localOnly=@()
    foreach($k in @($localCaches.Keys)){
        $sha=[string]$k
        if($listedSha.ContainsKey($sha)){ continue }
        $info=$localCaches[$sha]
        $bt=[string]$info.Tag
        if(-not $bt){ $bt=Get-SgEngineTagForCommit $sha $tagMap }
        if(-not $bt){
            # an older local build - one deeper lookup for its release name
            $apiMap2=Get-SgEngineTagMap
            foreach($k2 in @($apiMap2.Keys)){ if(-not $tagMap.ContainsKey($k2)){ $tagMap[$k2]=[string]$apiMap2[$k2] } }
            $bt=Get-SgEngineTagForCommit $sha $tagMap
        }
        $tn=$(if($bt){$bt}else{('build-'+$sha)})
        $localOnly+= [pscustomobject]@{ tag_name=$tn; Sha=$sha; Files=@($info.Files); ZipPath=[string]$info.ZipPath; SavedOn=[string]$info.SavedOn; BuildTag=$bt; LocalOnly=$true; assets=@(); body=''; published_at=$null }
    }
    # v0.3.47 (user: 'local offline is at the top? make it newest at top'):
    # local-only rollback builds used to be force-inserted at index 0, so an
    # old cached build sat above the newest release. Sort EVERY entry by its
    # date instead - GitHub releases by published_at, local builds by the
    # date their cache zip was saved. Ties fall back to the tag name.
    # v0.3.57 FIX (user: 'latest release is +1 and recent release is -1'): the
    # upstream maintainer BATCH-PUBLISHES releases seconds apart (live feed:
    # master-1175 was published 34 s AFTER master-1176), so the old
    # published_at sort put the true latest BELOW an older build and the
    # dialog then installed an older engine from the wrong-looking "newest"
    # row. Engine tags are master-<rev>-<sha>: the revision number is the
    # real order key. Feed position is the fallback for odd tags (bigger
    # index = newer), dates only break ties, local-only rollback entries
    # keep their date + are demoted when their tag number is unknown.
    $revKeyOf = { param([string]$tn,[int]$fbIdx)
        $rv=-1
        if($tn -match '^(?i)master-(\d+)-'){ $rv=0 - [int]$Matches[1] }
        if($rv -lt 0){ $rv=[Math]::Max($fbIdx,$fbIdx) }
        return $rv
    }
    $sortable=@()
    $feedCount=@($releases).Count
    for($fi=0;$fi -lt $feedCount;$fi++){
        $rel=$releases[$fi]
        $revKey=0
        if([string]$rel.tag_name -match '^(?i)master-(\d+)-'){ $revKey=0 - [int]$Matches[1] } else { $revKey=0 - 100000 - $fi }
        $rd=[datetime]::MinValue
        try {
            if($rel.published_at){ $rd=[datetime]$rel.published_at }
            elseif($rel.created_at){ $rd=[datetime]$rel.created_at }
        } catch {}
        $sortable += [pscustomobject]@{ Rev=$revKey; Date=$rd; Name=([string]$rel.tag_name); Entry=$rel }
    }
    foreach($le in $localOnly){
        $ld=[datetime]::MinValue
        if(-not [string]::IsNullOrWhiteSpace([string]$le.SavedOn)){
            try { $ld=[datetime]::Parse([string]$le.SavedOn,[System.Globalization.CultureInfo]::InvariantCulture) } catch {}
        }
        $leTag=[string]$le.tag_name
        $leRev=-1
        if($leTag -match '^(?i)master-(\d+)-'){ $leRev=0 - [int]$Matches[1] }
        if($leRev -ge 0){ $leRev=$feedCount + 1000 }
        $sortable += [pscustomobject]@{ Rev=$leRev; Date=$ld; Name=$leTag; Entry=$le }
    }
    $listEntries=New-Object System.Collections.ArrayList
    foreach($sv in @($sortable | Sort-Object -Property Rev,Date,Name)){ [void]$listEntries.Add($sv.Entry) }
    # v0.3.47 (user: 'auto pick the newest release'): select the first real
    # GitHub release, not a local-only rollback entry that happens to sort
    # above it. The user then only has to press Download and install.
    $newestReleaseIdx=0
    for($i=0;$i -lt $listEntries.Count;$i++){
        if($null -eq $listEntries[$i].PSObject.Properties['LocalOnly']){ $newestReleaseIdx=$i; break }
    }
    # v0.3.46: the list is rebuilt from a scriptblock so the (installed)
    # (local) markers can be refreshed after an update changes the installed
    # build - the selection is kept.
    $fillReleaseList={
        $selIdx=$releaseList.SelectedIndex
        $releaseList.Items.Clear()
        foreach($ent in $listEntries){
            $isLocal=($null -ne $ent.PSObject.Properties['LocalOnly'])
            $relDate=$(if($ent.published_at){([datetime]$ent.published_at).ToString('yyyy-MM-dd')}else{''})
            $rc=[string]$ent.Sha; $label=[string]$ent.tag_name
            if($isLocal){
                $rc=[string]$ent.Sha; $label=$(if([string]$ent.BuildTag){[string]$ent.BuildTag}else{('local build '+$ent.Sha)})
                $relDate=[string]$ent.SavedOn
            } else {
                $rc=[string](Get-SgEngineCommitFromTag ([string]$ent.tag_name))
            }
            $mark=''
            if($rc){
                $rcl=$rc.ToLowerInvariant()
                $isLocalCopy=$localCaches.ContainsKey($rcl)
                $isInstalled=($installedCommit -and ([string]$installedCommit).ToLowerInvariant() -eq $rcl)
                if($isInstalled -and $isLocalCopy){ $mark='   (installed, local)' }
                elseif($isInstalled){ $mark='   (installed)' }
                elseif($isLocalCopy){ $mark='   (local, offline)' }
            }
            [void]$releaseList.Items.Add(($label+'   ('+$relDate+')'+$mark))
        }
        if($selIdx -ge 0 -and $selIdx -lt $releaseList.Items.Count){ $releaseList.SelectedIndex=$selIdx }
        elseif($newestReleaseIdx -ge 0 -and $newestReleaseIdx -lt $releaseList.Items.Count){ $releaseList.SelectedIndex=$newestReleaseIdx }
        elseif($releaseList.Items.Count -gt 0){ $releaseList.SelectedIndex=0 }
    }
    & $fillReleaseList
    $showNotes={
        if($releaseList.SelectedIndex -lt 0 -or $releaseList.SelectedIndex -ge $listEntries.Count){ $notes.Text=''; return }
        $rel=$listEntries[$releaseList.SelectedIndex]
        $isLocalSel=($null -ne $rel.PSObject.Properties['LocalOnly'])
        $body=[string]$rel.body
        if($isLocalSel){
            $body=('LOCAL BUILD - stored on this computer'+"`r`n"+'The engine files of this build are kept locally (engines\cache-'+$rel.Sha+'.zip), so it can be installed again - or rolled back to - with no download at all.'+"`r`n"+'Select it and press Download and install... to roll the engine back to it.')
        }
        if([string]::IsNullOrWhiteSpace($body)){
            # v0.3.46: the rolling master releases have no release body, so the
            # changelog is built from the GitHub compare list between the
            # INSTALLED commit and this release (new features, fixes, and the
            # engine files that were added or removed).
            $relCommit=Get-SgEngineCommitFromTag ([string]$rel.tag_name)
            $summary=Get-SgEngineChangeSummary $installedCommit $relCommit '' '' $installedTag ([string]$rel.tag_name)
            if(-not [string]::IsNullOrWhiteSpace($summary)){ $body=$summary }
            else { $body=('(This release was published without notes, and GitHub did not answer the change list.)'+"`r`n"+'Open the releases page in a browser to read it - the button below does that.') }
        }
        $sb=New-Object System.Text.StringBuilder
        [void]$sb.Append($body)
        # v0.3.46: this release's engine files are on this computer - it can
        # be installed (or a previous build rolled back to) with no download.
        $relCommitN=[string](Get-SgEngineCommitFromTag ([string]$rel.tag_name))
        if($relCommitN -and -not $isLocalSel){
            $relCommitN=$relCommitN.ToLowerInvariant()
            if($localCaches.ContainsKey($relCommitN)){
                [void]$sb.Append("`r`n`r`nTHIS RELEASE IS ON THIS COMPUTER`r`n")
                [void]$sb.Append(('The engine files of this build are stored locally (engines\cache-'+$relCommitN+'.zip).'+"`r`n"+'Select it and press Download and install... - it is installed from that local copy,'+"`r`n"+'with no download at all. Any previous build kept on disk can be installed this way too.'))
            }
        }
        if($isLocalSel){
            $relLabelL=$(if([string]$rel.BuildTag){[string]$rel.BuildTag}else{Get-SgEngineTagForCommit ([string]$rel.Sha) $tagMap})
            $sumL=Get-SgEngineChangeSummary ([string]$rel.Sha) $installedCommit ('Rolling back to this build gives up the following changes ('+$relLabelL+' -> '+$installedTag+')') 'CHANGES YOU WOULD GIVE UP' $relLabelL $installedTag
            if(-not [string]::IsNullOrWhiteSpace($sumL)){
                [void]$sb.Append("`r`n`r`n")
                [void]$sb.Append($sumL)
            }
        }
        $winAssets=@($rel.assets | Where-Object { [string]$_.name -match '-win-' })
        if($winAssets.Count -gt 0){
            [void]$sb.Append("`r`n`r`nWindows packages in this release:`r`n")
            foreach($wa in $winAssets){ [void]$sb.Append(('  '+$wa.name+'  ('+[math]::Round($wa.size/1MB)+' MB)'+"`r`n")) }
        }
        $notes.Text=$sb.ToString()
    }
    $releaseList.Add_SelectedIndexChanged($showNotes)
    & $showNotes
    $variantLabel=New-Object System.Windows.Forms.Label; $variantLabel.Text='ENGINE VARIANT (what your current engine becomes)'; $variantLabel.Location=New-Object System.Drawing.Point(12,344); $variantLabel.Size=New-Object System.Drawing.Size(400,20); $variantLabel.ForeColor=$cMuted; $g.Controls.Add($variantLabel)
    $variant=[System.Windows.Forms.ComboBox]::new();; $variant.DropDownStyle='DropDownList';; $variant.Location=New-Object System.Drawing.Point(12,364); $variant.Size=New-Object System.Drawing.Size(280,26); $variant.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $variant.ForeColor=$cText; $g.Controls.Add($variant); Set-SgComboTheme $variant $g
    # The CUDA versions offered are read from the selected release itself, so
    # cuda11 / cuda12 / a future cuda13 all appear automatically. The driver's
    # own CUDA capability is read from nvidia-smi so Auto can pick a build the
    # driver can actually run.
    $script:SgDlgDriverCuda=''
    try {
        $smiCmd=Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
        if(-not $smiCmd){ foreach($smiCand in @("$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe","$env:WINDIR\System32\nvidia-smi.exe")){ if(Test-Path -LiteralPath $smiCand){ $smiCmd=$smiCand; break } } }
        # v0.3.50: new nvidia-smi drivers (621.40+) print 'CUDA UMD Version:
        # 13.5' instead of the old 'CUDA Version: X.Y' header - accept BOTH,
        # otherwise the driver capability showed as 'unreadable' on every
        # machine with the new driver.
        if($smiCmd){ # v0.3.53: bounded probe (4 s) instead of an unbounded wait
            $smiPath2=if($smiCmd.PSObject.Properties.Name -contains 'Source' -and $smiCmd.Source){ $smiCmd.Source } elseif($smiCmd.PSObject.Properties.Name -contains 'FullName') { $smiCmd.FullName } else { [string]$smiCmd }
            $smiProbe2=Start-SgSmiCapture $smiPath2 '' 4000
            if($smiProbe2.Text -match 'CUDA (?:UMD )?Version:\s*([0-9]+\.[0-9]+)'){ $script:SgDlgDriverCuda=$Matches[1] } }
    } catch {}
    # v0.3.50: the variant description used a far-too-dim gray (110,124,148)
    # and was unreadable on the dark background - use the standard muted
    # color ($cMuted) like every other caption, with a little more height.
    $variantDesc=New-Object System.Windows.Forms.Label; $variantDesc.Location=New-Object System.Drawing.Point(306,364); $variantDesc.Size=New-Object System.Drawing.Size(200,48); $variantDesc.ForeColor=$cMuted; $g.Controls.Add($variantDesc)
    # v0.3.56: independent side-by-side engine updater. The primary install
    # button intentionally leaves an already-installed CPU/Vulkan folder alone;
    # this control refreshes the chosen copy only and never changes the active
    # backend or EnginePath setting.
    $copyLabel=New-Object System.Windows.Forms.Label; $copyLabel.Text='UPDATE INSTALLED COPY (keeps active backend)'; $copyLabel.Location=New-Object System.Drawing.Point(520,344); $copyLabel.Size=New-Object System.Drawing.Size(182,20); $copyLabel.ForeColor=$cMuted; $g.Controls.Add($copyLabel)
    $copyVariant=[System.Windows.Forms.ComboBox]::new(); $copyVariant.DropDownStyle='DropDownList'; $copyVariant.Location=New-Object System.Drawing.Point(520,364); $copyVariant.Size=New-Object System.Drawing.Size(112,26); $copyVariant.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $copyVariant.ForeColor=$cText; [void]$copyVariant.Items.Add('CPU'); [void]$copyVariant.Items.Add('Vulkan'); $copyVariant.SelectedIndex=0; $g.Controls.Add($copyVariant); Set-SgComboTheme $copyVariant $g
    $copyUpdateBtn=New-Object System.Windows.Forms.Button; $copyUpdateBtn.Text='Update'; $copyUpdateBtn.Location=New-Object System.Drawing.Point(638,362); $copyUpdateBtn.Size=New-Object System.Drawing.Size(64,28); $copyUpdateBtn.FlatStyle='Flat'; $copyUpdateBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $copyUpdateBtn.ForeColor=$cText; $g.Controls.Add($copyUpdateBtn)
    $tip.SetToolTip($copyVariant,'Updates only the selected side-by-side engine copy.'+"`r`n"+'The active backend, models and settings stay unchanged.')
    # v0.3.50: 'ALSO MAKE AVAILABLE' is irrelevant until an engine is already
    # installed (a new user has no variants to make extra copies of). Hidden
    # by default; the variant rebuild below turns it on only for updates.
    $extraLabel=New-Object System.Windows.Forms.Label; $extraLabel.Text='ALSO MAKE AVAILABLE - extra variants in their own folders (switch later via Hardware / Setup):'; $extraLabel.Location=New-Object System.Drawing.Point(12,414); $extraLabel.Size=New-Object System.Drawing.Size(690,16); $extraLabel.ForeColor=$cMuted; $extraLabel.Visible=$false; $g.Controls.Add($extraLabel)
    $extraFlow=New-Object System.Windows.Forms.FlowLayoutPanel; $extraFlow.Location=New-Object System.Drawing.Point(12,432); $extraFlow.Size=New-Object System.Drawing.Size([Math]::Max(200, $g.ClientSize.Width - 24),30); $extraFlow.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $extraFlow.WrapContents=$false; $g.Controls.Add($extraFlow)
    $variantLabelOf={
        param($key)
        if($key -like 'cuda*'){ return ('CUDA '+$key.Substring(4)+' (NVIDIA)  ') }
        switch($key){ 'vulkan' { return 'Vulkan (any GPU)  ' } 'rocm' { return 'AMD ROCm  ' } 'sycl' { return 'Intel SYCL  ' } 'cpu' { return 'CPU only  ' } }  # trailing spaces: CheckBox.AutoSize under-measures at 150% DPI and clips the last glyph
        return $key
    }
    $resolveAuto={
        param($availKeys)
        $key='vulkan'; $detail='no NVIDIA card detected - Vulkan runs on most GPUs'
        try {
            $physGpus=@(Get-GpuInventory | Where-Object { -not $_.IsVirtual })
            if(@($physGpus | Where-Object { $_.Vendor -eq 'NVIDIA' }).Count -gt 0){
                $cands=@($availKeys | Where-Object { $_ -like 'cuda*' })
                if($cands.Count -gt 0){
                    $detail='NVIDIA GPU detected'
                    $pick=$null
                    if($script:SgDlgDriverCuda){
                        $dMaj=0
                        try { $dMaj=[int](([string]$script:SgDlgDriverCuda).Split('.')[0]) } catch { $dMaj=0 }
                        foreach($c in $cands){ $cMaj=0; try { $cMaj=[int]($c.Substring(4).Split('.')[0]) } catch { $cMaj=0 }; if($cMaj -le $dMaj){ $pick=$c; break } }
                        if($pick){ $detail=('NVIDIA GPU detected - newest CUDA build your driver (up to CUDA '+$script:SgDlgDriverCuda+') supports') }
                    }
                    if(-not $pick){ $pick=$cands[0]; if(-not $script:SgDlgDriverCuda){ $detail='NVIDIA GPU detected - newest CUDA build in this release (driver capability unreadable)' } }
                    $key=$pick
                } else { $detail='NVIDIA GPU detected, but this release ships no CUDA build - Vulkan' }
            }
        } catch {}
        return @($key,$detail)
    }
    $syncInstallOptions={
        $vIdxNow=$variant.SelectedIndex
        $primaryNow='auto'
        if($vIdxNow -ge 0 -and $vIdxNow -lt $script:SgDlgKeys.Count){ $primaryNow=[string]$script:SgDlgKeys[$vIdxNow] }
        $detailNow=''
        if($primaryNow -eq 'auto'){ $r=& $resolveAuto $script:SgDlgConcrete; $primaryNow=[string]$r[0]; $detailNow=[string]$r[1] }
        $desc=''
        if($vIdxNow -eq 0){
            $desc=('Auto picks '+(& $variantLabelOf $primaryNow)+' - '+$detailNow+'.')
        } elseif($primaryNow -like 'cuda*'){
            $desc=('For NVIDIA cards using CUDA '+$primaryNow.Substring(4)+' - the fastest option.')
            if($script:SgDlgDriverCuda){ $desc+=(' Your driver supports up to CUDA '+$script:SgDlgDriverCuda+' - a higher CUDA build may not start on it.') } else { $desc+=' The driver CUDA version could not be read - if the engine fails to start, pick a lower CUDA version or Vulkan.' }
        } else {
            switch($primaryNow){
                'vulkan' { $desc='Runs on almost any modern GPU - NVIDIA, AMD and Intel. Slightly slower than a native CUDA build, but the most compatible choice.' }
                'rocm' { $desc='For supported AMD Radeon cards (official ROCm build). If it fails to start on your card, switch to Vulkan. No CUDA runtime is needed.' }
                'sycl' { $desc='For Intel Arc and integrated Intel graphics (SYCL build). Not in every release - Vulkan is the safe alternative.' }
                'cpu' { $desc='Needs no graphics card at all. Works on any PC but is much slower - mainly for testing or small models.' }
            }
        }
        $variantDesc.Text=$desc
        foreach($k in @($script:SgDlgConcrete)){
            $cb=$script:SgDlgExtras[$k]
            if($null -eq $cb){ continue }
            # v0.3.50: on NVIDIA with a CUDA primary, the CUDA extra variant is
            # REQUIRED (the running engine needs cudart) - a LOCKED checked box,
            # never an optional-looking empty box the user 'cannot check off'.
            # If the primary is deliberately switched to Vulkan/CPU, the CUDA
            # extra becomes a normal optional checkbox again.
            if ($script:SgHasNvidia -and $k -like 'cuda*' -and $primaryNow -like 'cuda*') {
                $cb.Checked = $true; $cb.Enabled = $false
            } elseif($k -eq $primaryNow){ $cb.Enabled=$false; $cb.Checked=$false } else { $cb.Enabled=$true }
        }
        # cudart is REQUIRED for CUDA builds and is downloaded automatically
        # (version-matched) whenever a CUDA variant is selected - nothing to
        # configure, no checkbox, no note.
    }
    # v0.3.5: NVIDIA-only defaults. An NVIDIA card never runs AMD ROCm
    # engine files, so default to filtering them out when NVIDIA is detected.
    $script:SgHasNvidia=$false
    try { $script:SgHasNvidia=(@(Get-GpuInventory | Where-Object { -not $_.IsVirtual -and $_.Vendor -eq 'NVIDIA' }).Count -gt 0) } catch {}
    $script:SgNvidiaOnly=[bool]$script:SgHasNvidia
    $syncVariantCombo={
        if($releaseList.SelectedIndex -lt 0 -or $releaseList.SelectedIndex -ge $listEntries.Count){ return }
        $rel=$listEntries[$releaseList.SelectedIndex]
        if($null -ne $rel.PSObject.Properties['LocalOnly']){
            # A local build has no release assets - its engine family comes
            # from the files that are stored on this computer.
            $famL=Get-SgEngineFamilyOfFiles @($rel.Files)
            $keyL=$famL
            if($famL -eq 'cuda'){
                if(@($rel.Files) -contains 'cublas64_12.dll'){ $keyL='cuda12' }
                elseif(@($rel.Files) -contains 'cublas64_11.dll'){ $keyL='cuda11' }
                else { $keyL='cuda12' }
            }
            $script:SgDlgConcrete=@(); $script:SgDlgKeys=@('auto')
            # A local build has no extra variants - the dictionary must
            # still EXIST, the install handler reads it.
            $script:SgDlgExtras=@{}
            $lblL='the stored engine'
            if($keyL -ne '?'){ $lblL=[string](& $variantLabelOf $keyL) }
            $variant.Items.Clear()
            [void]$variant.Items.Add(('Local build - '+$lblL))
            $variant.SelectedIndex=0
            return
        }
        $cudaVers=@()
        foreach($a in @($rel.assets)){ $an=[string]$a.name; if($an -match 'bin-win-cuda([0-9]+(?:\.[0-9]+)?)-x64\.zip'){ $cudaVers+=$Matches[1] } }
        $cudaVers=@($cudaVers | Sort-Object -Unique | Sort-Object -Property { $v=[string]$_; if($v -notmatch '\.'){ $v=$v+'.0' }; [version]$v } -Descending)
        $concrete=@()
        foreach($cv in $cudaVers){ $concrete+=('cuda'+$cv) }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-vulkan-x64.zip' }).Count -gt 0){ $concrete+='vulkan' }
        # v0.3.5: with NVIDIA-only on, the AMD ROCm packages are filtered out
        # entirely (an ROCm engine can never run on an NVIDIA card).
        if(-not $script:SgNvidiaOnly){
            if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-rocm*' }).Count -gt 0){ $concrete+='rocm' }
        } else {
            [void]$log.Add('NVIDIA-only mode: AMD ROCm engine packages are not offered or downloaded.')
        }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-sycl*' }).Count -gt 0){ $concrete+='sycl' }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-cpu-x64.zip' }).Count -gt 0){ $concrete+='cpu' }
        $script:SgDlgConcrete=$concrete
        $script:SgDlgKeys=@('auto')+$concrete
        $variant.Items.Clear()
        [void]$variant.Items.Add('Auto (recommended for my hardware)')
        foreach($k in $concrete){ [void]$variant.Items.Add((& $variantLabelOf $k)) }
        if($variant.Items.Count -gt 0){ $variant.SelectedIndex=0 }
        while($extraFlow.Controls.Count -gt 0){ $extraFlow.Controls.RemoveAt(0) }
        $newExtras=@{}
        # v0.3.50 visibility split: the NVIDIA-only toggle ALWAYS shows (it
        # scopes the primary download, relevant even on a fresh install);
        # the extra-variant checkboxes hide until an engine is installed.
        $sgExtrasRelevant = ($installedCommit -ne '')
        # v0.3.5: NVIDIA-only option - an AMD ROCm engine can never run on an
        # NVIDIA card, so with this on the AMD packages are not even offered
        # (nothing downloads that the user has no reason to want). Default ON
        # when an NVIDIA GPU was detected.
        if($script:SgHasNvidia){
            $nvCb=New-Object System.Windows.Forms.CheckBox; $nvCb.Text='NVIDIA only - skip AMD (ROCm) packages (not needed for NVIDIA)'; $nvCb.AutoSize=$true; $nvCb.Checked=$script:SgNvidiaOnly; $nvCb.ForeColor=$cMuted
            $tip.SetToolTip($nvCb,'ROCm engine files only run on AMD GPUs - on NVIDIA they are never'+"`r`n"+'downloaded or shown. Vulkan and SYCL stay available.')
            $nvCb.Add_CheckedChanged({
                if($script:SgNvidiaOnly -ne $nvCb.Checked){ $script:SgNvidiaOnly=$nvCb.Checked; & $syncVariantCombo }
            })
            [void]$extraFlow.Controls.Add($nvCb)
        }
        foreach($k in $concrete){
            # v0.3.50: CUDA variants are only offered on NVIDIA machines - an
            # AMD or Intel user has no use for an extra CUDA copy and should
            # never see the checkbox.
            if ($k -like 'cuda*' -and -not $script:SgHasNvidia) { continue }
            $cb=New-Object System.Windows.Forms.CheckBox; $cb.Text=(& $variantLabelOf $k); $cb.AutoSize=$true; $cb.ForeColor=$cMuted; $cb.Tag=$k; $cb.Visible=$sgExtrasRelevant
            $cb.Add_CheckedChanged($syncInstallOptions)
            [void]$extraFlow.Controls.Add($cb)
            $newExtras[$k]=$cb
        }
        $script:SgDlgExtras=$newExtras
        try { $extraLabel.Visible = $sgExtrasRelevant; $extraFlow.Visible = $true } catch {}
        & $syncInstallOptions
    }
    $releaseList.Add_SelectedIndexChanged({ & $syncVariantCombo })
    & $syncVariantCombo
    # MODELS section: only models that need attention are listed (updates
    # available or not installed); up-to-date models do not appear.
    $modelsLabelText=$(if($script:SgDlgModels.Count -gt 0){'MODELS - '+$script:SgDlgModels.Count+' update(s) available (checked = install; uncheck all for engine only):'}else{'MODELS - all known models are up to date.'})
    if($modelFailed.Count -gt 0){ $modelsLabelText+=' (some sources could not be checked - offline?)' }
    $modelsLabel=New-Object System.Windows.Forms.Label; $modelsLabel.Text=$modelsLabelText; $modelsLabel.Location=New-Object System.Drawing.Point(12,470); $modelsLabel.Size=New-Object System.Drawing.Size(690,16); $modelsLabel.ForeColor=$cMuted; $g.Controls.Add($modelsLabel)
    $modelsList=New-Object System.Windows.Forms.CheckedListBox; $modelsList.Location=New-Object System.Drawing.Point(12,488); $modelsList.Size=New-Object System.Drawing.Size(690,64); $modelsList.CheckOnClick=$true; $modelsList.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $modelsList.ForeColor=$cText; $modelsList.BorderStyle='FixedSingle'
    foreach($mi in $script:SgDlgModels){
        [void]$modelsList.Items.Add(($mi.Name+'   ('+(Format-SgModelSize $mi.RemoteSize)+' download'+$(if($mi.Status -eq 'update available'){', update'}else{', new install'})+')'))
        $modelsList.SetItemChecked($modelsList.Items.Count-1,$true)
    }
    $modelsList.Visible=($script:SgDlgModels.Count -gt 0)
    $g.Controls.Add($modelsList)
    $modelBackupCheck=New-Object System.Windows.Forms.CheckBox; $modelBackupCheck.Text='Back up the old model files first (renamed to <name>.old-<time> - instant; the newest 3 backups are kept)'; $modelBackupCheck.Location=New-Object System.Drawing.Point(12,590); $modelBackupCheck.Size=New-Object System.Drawing.Size(690,22); $modelBackupCheck.ForeColor=$cMuted; $modelBackupCheck.Visible=(($script:SgDlgModels.Count -gt 0) -and -not [string]::IsNullOrEmpty([string]$installedCommit)); $g.Controls.Add($modelBackupCheck)
    # v0.3.50 (user): the backup checkbox must not be pre-checked blindly.
    # When Sootglass finds NO old model files (fresh install, or a precision
    # whose files were never downloaded) there is nothing to back up - the
    # install would just overwrite nothing-named backups. Pre-check it only
    # when at least one of the selected models really has a local file
    # (LocalSize > 0). A per-file guard in the install keeps it honest: a
    # model without an old file is never 'backed up'.
    $sgAnyOldModel=$false
    foreach($miB in @($script:SgDlgModels)){ try { if([int64]$miB.LocalSize -gt 0){ $sgAnyOldModel=$true; break } } catch {} }
    $modelBackupCheck.Checked=$sgAnyOldModel
    # v0.3.4: MODEL PRECISION - choose how the diffusion model and the text
    # encoder LLM are quantized. Changing it repopulates the MODELS list
    # above; the existing download/install machinery fetches exactly the
    # files that differ from the local ones and repoints the settings.
    $script:SgDlgVariant='quantized'
    if(@('quantized','q8','bf16') -contains $Preselect){ $script:SgDlgVariant=$Preselect }
    else {
        try {
            $llmName=[System.IO.Path]::GetFileName([string]$script:Settings['LlmPath'])
            if($llmName -like '*BF16*'){ $script:SgDlgVariant='bf16' } elseif($llmName -like '*Q8_0*'){ $script:SgDlgVariant='q8' }
        } catch {}
    }
    $precLabel=New-Object System.Windows.Forms.Label; $precLabel.Text='MODEL PRECISION:'; $precLabel.Location=New-Object System.Drawing.Point(12,564); $precLabel.Size=New-Object System.Drawing.Size(110,20); $precLabel.ForeColor=$cMuted; $g.Controls.Add($precLabel)
    $precCombo=New-Object System.Windows.Forms.ComboBox;; $precCombo.DropDownStyle='DropDownList'; $precCombo.Location=New-Object System.Drawing.Point(126,560); $precCombo.Size=New-Object System.Drawing.Size(240,26); $precCombo.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $precCombo.ForeColor=$cText; $g.Controls.Add($precCombo); Set-SgComboTheme $precCombo $g
    [void]$precCombo.Items.Add('Quantized  (default, ~11 GB)')
    [void]$precCombo.Items.Add('High quality - Q8 LLM  (~15 GB)')
    [void]$precCombo.Items.Add('Full 16-bit BF16  (~28 GB)')
    $precCombo.SelectedIndex = $(switch($script:SgDlgVariant){ 'bf16' {2} 'q8' {1} default {0} })
    $precHelp=Add-Button $g 'Precision?' 380 556 100 28
    # v0.3.50 (user request): on a FIRST SETUP there is no engine yet -
    # 'Download models only...' makes no sense before one is installed, so
    # the button stays hidden until an engine exists (it re-appears right
    # after an in-dialog engine install succeeded).
    $modelsOnlyBtn=Add-Button $g 'Download models only...' 492 556 210 28; $modelsOnlyBtn.AccessibleName='Download only the selected precision model files'; $modelsOnlyBtn.Enabled=($script:SgDlgModels.Count -gt 0); $modelsOnlyBtn.Visible=(-not [string]::IsNullOrEmpty([string]$installedCommit))
    $tip.SetToolTip($modelsOnlyBtn,'Downloads only checked missing or updated model files.'+"`r`n"+'The installed engine runtime is never touched.')
    $modelsOnlyBtn.Add_Click({
        $selectedVariant=[string]$script:SgDlgVariant
        $selectedModels=@()
        foreach($idx in $modelsList.CheckedIndices){
            if($idx -ge 0 -and $idx -lt $script:SgDlgModels.Count){ $selectedModels+=,$script:SgDlgModels[$idx] }
        }
        $g.Hide()
        try { Show-SgModelVariantDownload $Owner $selectedVariant $selectedModels } finally { $g.Close() }
    })
    $tip.SetToolTip($precCombo,'How models are stored: quantized (small, fast) or full BF16'+"`r`n"+'(best quality, ~28 GB; Auto-fit manages limited VRAM).')
    $precHelp.Add_Click({
        [System.Windows.Forms.MessageBox]::Show($g,(@"
MODEL PRECISION - what the options mean

The two big models behind every image are the DIFFUSION model (paints the image) and the TEXT ENCODER LLM (reads your prompt). Each exists in several precisions - how many bytes store each number of the network:

- Quantized (default, ~11 GB total): diffusion as int8 (5.4 GB) + LLM as 4-bit Q4 GGUF (5.7 GB). ~8x smaller than 16-bit with a barely visible quality loss. Fastest load, smallest VRAM use. Recommended.

- High quality - Q8 LLM (~15 GB total): diffusion stays int8, the LLM becomes near-lossless 8-bit Q8 (9.5 GB). Slightly better prompt understanding.

- Full 16-bit BF16 (~28 GB total): the reference quality build - BF16 IS the 16-bit build (there is no separate FP16 file). Diffusion 10.2 GB + LLM 17.9 GB. Downloads are twice as big and load slower, and the pair does not fit in a 12 GB GPU at once - the engine automatically offloads parts to system RAM, so each image renders slower.

Switching downloads only the files that are not already on disk and updates the settings. You can switch back any time - the old files are kept as backups and disk space is only used by the variants you actually download.
"@
),'What is model precision?',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
    })
    $precCombo.Add_SelectedIndexChanged({
        $newVar = $(switch($precCombo.SelectedIndex){ 2 {'bf16'} 1 {'q8'} default {'quantized'} })
        if($newVar -eq $script:SgDlgVariant){ return }
        $precCombo.Enabled=$false
        try {
            $g.Cursor=[System.Windows.Forms.Cursors]::WaitCursor
            $script:SgDlgVariant=$newVar
            $allInfos=@(Get-SgModelUpdateInfo $newVar)
            $script:SgDlgModels=@($allInfos | Where-Object { $_.Status -eq 'update available' -or $_.Status -eq 'not installed' })
            $modelsList.Items.Clear()
            foreach($mi in $script:SgDlgModels){
                [void]$modelsList.Items.Add(($mi.Name+'   ('+(Format-SgModelSize $mi.RemoteSize)+' download'+$(if($mi.Status -eq 'update available'){', update'}else{', new install'})+')'))
                $modelsList.SetItemChecked($modelsList.Items.Count-1,$true)
            }
            $modelsList.Visible=($script:SgDlgModels.Count -gt 0)
            # v0.3.50: the backup checkbox also needs an ENGINE to make sense
            # (nothing to back up on a fresh install) - same rule as the
            # 'Download models only...' button. And the pre-check follows the
            # old-files rule: checked only when a selected model has a local
            # file of this precision to back up.
            $modelBackupCheck.Visible=(($script:SgDlgModels.Count -gt 0) -and -not [string]::IsNullOrEmpty([string]$installedCommit))
            $sgAnyOldModel=$false
            foreach($miB in @($script:SgDlgModels)){ try { if([int64]$miB.LocalSize -gt 0){ $sgAnyOldModel=$true; break } } catch {} }
            $modelBackupCheck.Checked=$sgAnyOldModel
            $modelsLabel.Text=$(if($script:SgDlgModels.Count -gt 0){'MODELS - '+$script:SgDlgModels.Count+' file(s) of the selected precision are missing (checked = download and install):'}else{'MODELS - all files of the selected precision are already on disk.'})
            $modelsOnlyBtn.Enabled=($script:SgDlgModels.Count -gt 0)
        } catch { $modelsOnlyBtn.Enabled=$false; $modelsLabel.Text=('The precision check failed: '+$_.Exception.Message) }
        finally { $g.Cursor=[System.Windows.Forms.Cursors]::Default; $precCombo.Enabled=$true }
    })
    $installBtn=New-Object System.Windows.Forms.Button; $installBtn.Text='Download and install...'; $installBtn.Location=New-Object System.Drawing.Point(12,618); $installBtn.Size=New-Object System.Drawing.Size(180,32); $installBtn.FlatStyle='Flat'; $installBtn.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $installBtn.ForeColor=[System.Drawing.Color]::White; $g.Controls.Add($installBtn)
    $restoreBtn=New-Object System.Windows.Forms.Button; $restoreBtn.Text='Restore a backup...'; $restoreBtn.Location=New-Object System.Drawing.Point(202,618); $restoreBtn.Size=New-Object System.Drawing.Size(150,32); $restoreBtn.FlatStyle='Flat'; $restoreBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $restoreBtn.ForeColor=$cText; $g.Controls.Add($restoreBtn)
    $pageBtn=New-Object System.Windows.Forms.Button; $pageBtn.Text='Open releases page'; $pageBtn.Location=New-Object System.Drawing.Point(362,618); $pageBtn.Size=New-Object System.Drawing.Size(150,32); $pageBtn.FlatStyle='Flat'; $pageBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $pageBtn.ForeColor=$cText; $g.Controls.Add($pageBtn)
    # v0.3.45: activity indicator shown while an install is running - the
    # marquee keeps moving whenever messages are pumped, so the user can see
    # at a glance that work continues (the dialog also stays responsive now).
    $busyBar=New-Object System.Windows.Forms.ProgressBar; $busyBar.Style='Marquee'; $busyBar.MarqueeAnimationSpeed=25; $busyBar.Location=New-Object System.Drawing.Point(12,710); $busyBar.Size=New-Object System.Drawing.Size(690,6); $busyBar.Visible=$false; $g.Controls.Add($busyBar)
    # v0.3.3 (fixed v0.3.45): when only SOME engine files are lost, offer an
    # instant local repair from the per-commit cache zip instead of a full
    # download. The cache must belong to the INSTALLED commit - repairing
    # from a different commit would create a mixed-version engine.
    $script:SgDlgRepair=$null
    try { $script:SgDlgRepair=Get-SgEngineCacheInfo $engineBin } catch { $script:SgDlgRepair=$null }
    $closeBtn=New-Object System.Windows.Forms.Button; $closeBtn.Text='Close'; $closeBtn.Location=New-Object System.Drawing.Point(630,618); $closeBtn.Size=New-Object System.Drawing.Size(80,32); $closeBtn.FlatStyle='Flat'; $closeBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $closeBtn.ForeColor=$cText; $g.Controls.Add($closeBtn)
    $status=New-Object System.Windows.Forms.Label; $status.Location=New-Object System.Drawing.Point(12,658); $status.Size=New-Object System.Drawing.Size(690,50); $status.ForeColor=$cMuted; # v0.3.50 (user request): say up front that the small CPU and Vulkan builds
# are added automatically, so nobody expects a second huge download.
$status.Text='Pick a release above to read its changelog. The engine is backed up before anything changes; models download only when selected. Every engine download also auto-installs the small CPU + Vulkan fallback builds (a few dozen MB total - exact sizes shown before install). Restore a backup... rolls back.'; $g.Controls.Add($status)
    $repairBtn=New-Object System.Windows.Forms.Button; $repairBtn.Text='Repair files...'; $repairBtn.Location=New-Object System.Drawing.Point(522,618); $repairBtn.Size=New-Object System.Drawing.Size(100,32)
    # v0.3.46 tooltip audit: updater controls.
    $utip=New-Object System.Windows.Forms.ToolTip; $utip.AutoPopDelay=300000; $utip.InitialDelay=300; Add-SgTipDispose $utip $releaseList
    $utip.SetToolTip($releaseList,'Select a version to see its release notes below.')
    $utip.SetToolTip($notes,'Release notes for the selected version (read-only).')
    $utip.SetToolTip($modelBackupCheck,'Keep a copy of the current engine files (renamed .old-<time>),'+"`r`n"+'so the update can be rolled back.')
    $utip.SetToolTip($precHelp,'Explains the numeric precision choices (full 16-bit BF16 vs quantized'+"`r`n"+'q8/q4: speed and VRAM vs quality).')
    $utip.SetToolTip($installBtn,'Download the selected release and install it. Only engine files are touched'+"`r`n"+'- your models, prompts, outputs and settings stay.')
    $utip.SetToolTip($pageBtn,'Open the releases page in your browser.')
    $utip.SetToolTip($repairBtn,'Verify the installed engine files and re-download anything damaged or missing.'); $repairBtn.FlatStyle='Flat'; $repairBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $repairBtn.ForeColor=$cText; $repairBtn.Visible=($null -ne $script:SgDlgRepair -and [string]$script:SgDlgRepair.Commit -eq [string]$installedCommit); $g.Controls.Add($repairBtn)
    if($script:SgDlgRepair){
        $repInfo=$script:SgDlgRepair
        if([string]$repInfo.Commit -eq [string]$installedCommit){
            $status.Text=('SMART REPAIR AVAILABLE: '+$repInfo.Missing.Count+' engine file(s) missing ('+(($repInfo.Missing | Select-Object -First 3) -join ', ')+$(if($repInfo.Missing.Count -gt 3){', ...'}else{''})+') and the local cache zip for build '+$repInfo.Commit+' has them. Use Repair files... - no download needed.')
        } else {
            $status.Text=('Some engine file(s) are missing, but the local cache zip is for build '+$repInfo.Commit+' while build '+$installedCommit+' is installed - repairing from it would mix versions, so Repair files... is hidden. Use Download and install... instead.')
        }
    }
    $pageBtn.Add_Click({ try { Start-Process 'https://github.com/leejet/stable-diffusion.cpp/releases' } catch { [System.Windows.Forms.MessageBox]::Show($g,'The releases page could not be opened. Visit github.com/leejet/stable-diffusion.cpp and open Releases.','Engine update')|Out-Null } })
    $copyUpdateBtn.Add_Click({
        if($script:SgEngineUpdateBusy){ return }
        if($releaseList.SelectedIndex -lt 0){ [System.Windows.Forms.MessageBox]::Show($g,'Select a release first.','Update installed copy')|Out-Null; return }
        $rel=$listEntries[$releaseList.SelectedIndex]
        if($null -ne $rel.PSObject.Properties['LocalOnly']){ [System.Windows.Forms.MessageBox]::Show($g,'A locally cached build cannot refresh a different side-by-side copy. Select a published release first.','Update installed copy')|Out-Null; return }
        $key=[string]$copyVariant.SelectedItem.ToLowerInvariant()
        $asset=@($rel.assets | Where-Object { if($key -eq 'vulkan'){ [string]$_.name -like '*bin-win-vulkan-x64.zip' } else { [string]$_.name -like '*bin-win-cpu-x64.zip' } } | Select-Object -First 1)
        if($asset.Count -eq 0){ [System.Windows.Forms.MessageBox]::Show($g,('The selected release does not include a '+$key.ToUpperInvariant()+' package. Choose another release.'),'Update installed copy')|Out-Null; return }
        $answer=[System.Windows.Forms.MessageBox]::Show($g,('Update the installed '+$key.ToUpperInvariant()+' engine copy to '+$rel.tag_name+'?`r`n`r`nThe active backend and its engine are not changed. Models, outputs and settings are not touched. A compressed backup of the old copy is kept.' -replace '`r`n',[Environment]::NewLine),'Update installed copy',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
        if($answer -ne [System.Windows.Forms.DialogResult]::Yes){ return }
        $script:SgEngineUpdateBusy=$true
        $copyUpdateBtn.Enabled=$false; $copyVariant.Enabled=$false; $releaseList.Enabled=$false; $installBtn.Enabled=$false; $restoreBtn.Enabled=$false; $repairBtn.Enabled=$false
        try {
            # The active engine may live in bin (fresh/default install) or in
            # engines\<variant> (side-by-side install). Resolve the shared
            # engines root in both cases - never create engines\engines.
            $engineParent=[System.IO.Path]::GetDirectoryName($engineBin)
            $engineRoot=if([System.IO.Path]::GetFileName($engineParent).TrimEnd('\') -ieq 'engines'){ $engineParent } else { Join-Path $engineParent 'engines' }
            $target=Join-Path $engineRoot $key
            $result=Install-SgEngineVariantPackage $asset[0] $key $target $status $log
            $status.Text=('Updated the '+$key.ToUpperInvariant()+' engine copy: '+$result.Version)
            [System.Windows.Forms.MessageBox]::Show($g,('The '+$key.ToUpperInvariant()+' engine copy was updated and verified working.'+"`r`n`r`n"+'Active backend: unchanged'+"`r`n"+'Settings and models: unchanged'),'Installed copy updated',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        } catch {
            $status.Text=('The '+$key.ToUpperInvariant()+' engine copy update failed: '+$_.Exception.Message)
            [System.Windows.Forms.MessageBox]::Show($g,('The engine copy was not changed.`r`n`r`n'+$_.Exception.Message),'Installed copy update failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        } finally {
            $script:SgEngineUpdateBusy=$false
            $copyUpdateBtn.Enabled=$true; $copyVariant.Enabled=$true; $releaseList.Enabled=$true; $installBtn.Enabled=$true; $restoreBtn.Enabled=$true; $repairBtn.Enabled=$true
        }
    })
    $closeBtn.Add_Click({
        if($script:SgEngineUpdateBusy){
            if([System.Windows.Forms.MessageBox]::Show($g,'Cancel the engine update? If engine files were already replaced, the previous engine will be restored from the backup before the dialog returns.','Cancel engine update',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question) -ne [System.Windows.Forms.DialogResult]::Yes){ return }
            $script:SgEngineUpdateCancel=$true
            # v0.3.45 (fix): the button is about to be disabled while it holds
            # focus; the framework then moves focus to the next tab-stop and
            # that was the release-notes box, which selects ALL its text when
            # it receives activation focus. Send focus to the neutral release
            # list explicitly instead.
            try { $g.ActiveControl=$releaseList } catch {}
            Set-SgButtonText $closeBtn 'Cancelling...'; $closeBtn.Enabled=$false
            return
        }
        $g.Close()
    })
    $g.Add_FormClosing({
        if($script:SgEngineUpdateBusy){
            $_.Cancel=$true
            try { $closeBtn.PerformClick() } catch {}
        }
    })
    # v0.3.45 (fix): when a modal (Cancel confirm / failed notice) closes, the
    # form re-activates - and a .NET Framework TextBox that receives focus as
    # part of form activation gets its WHOLE text selected (same as tab
    # focus). The release-notes box lit up fully after every cancel/click on
    # a message box. On every activation: if the notes box holds focus,
    # collapse its selection and move focus to the neutral release list.
    $g.Add_Activated({
        try {
            if($notes.Focused){ $notes.Select(0,0); [void]$releaseList.Focus() }
        } catch {}
    })
    $restoreBtn.Add_Click({ Show-SgEngineBackupRestore $g $enginePath $engineBin $log $stamp })
    $repairBtn.Add_Click({
        $rep=$script:SgDlgRepair
        if(-not $rep){ return }
        # v0.3.45 (fix): same guard as Restore a backup - never write engine
        # files while an engine process is live (sharing violations / partial
        # repair mid-generation).
        $busyR=@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue)
        if($busyR.Count -gt 0){ [System.Windows.Forms.MessageBox]::Show($g,'sd-cli or sd-server is currently running. Wait for it to finish before repairing engine files.','Engine repair',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null; return }
        try {
            $fixed=@()
            $archiveR=[System.IO.Compression.ZipFile]::OpenRead([string]$rep.ZipPath)
            try {
                foreach($nR in $rep.Missing){
                    $entryR=@($archiveR.Entries | Where-Object { [System.IO.Path]::GetFileName([string]$_.FullName) -eq $nR } | Select-Object -First 1)
                    if(-not $entryR){ throw ('The cache zip does not contain '+$nR+'.') }
                    $esR=$entryR.Open()
                    try { $fsR=[System.IO.File]::Create((Join-Path $engineBin $nR)); try { $esR.CopyTo($fsR) } finally { $fsR.Dispose() } } finally { $esR.Dispose() }
                    $fixed+=$nR
                }
            } finally { $archiveR.Dispose() }
            $vOut=Get-SgEngineVersionOutput $enginePath
            if([string]::IsNullOrWhiteSpace($vOut)){ throw 'The missing files were restored, but sd-cli.exe still does not start (no version output). The engine may need a different variant - use Download and install... instead.' }
            [void]$log.Add(('Smart repair: restored '+$fixed.Count+' file(s) from local cache zip '+$rep.ZipPath+': '+(($fixed | Sort-Object) -join ', ')))
            $repairBtn.Visible=$false
            $script:SgDlgRepair=$null
            [System.Windows.Forms.MessageBox]::Show($g,("Repair complete - no download was needed.`r`n`r`nRestored from the local cache (commit "+$rep.Commit+"):`r`n  "+(($fixed | Sort-Object) -join "`r`n  ")+"`r`n`r`nEngine check: "+$vOut),'Engine repaired',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        } catch {
            [void]$log.Add(('ERROR in smart repair: '+$_.Exception.Message))
            [System.Windows.Forms.MessageBox]::Show($g,("The repair from the local cache failed:`r`n`r`n"+$_.Exception.Message+"`r`n`r`nUse Download and install... for a full fresh download."),'Engine repair failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        }
    })
    $installBtn.Add_Click({
        # v0.3.46: remember what was installed BEFORE this run - the panel
        # refresh below overwrites those variables, and the closing message
        # must still name the PREVIOUS build.
        $prevInstalledTag=$installedTag
        $prevInstalledCommit=$installedCommit
        if($releaseList.SelectedIndex -lt 0){ [System.Windows.Forms.MessageBox]::Show($g,'Select a release first.','Engine update')|Out-Null; return }
        $rel=$listEntries[$releaseList.SelectedIndex]; $relTag=[string]$rel.tag_name
        $isLocalEntry=($null -ne $rel.PSObject.Properties['LocalOnly'])
        # Re-derive the variants actually present in the SELECTED release (the
        # dropdown is built from the latest release; older ones may differ).
        $availKeys=@()
        $cudaVers=@()
        foreach($a in @($rel.assets)){ $an=[string]$a.name; if($an -match 'bin-win-cuda([0-9]+(?:\.[0-9]+)?)-x64\.zip'){ $cudaVers+=$Matches[1] } }
        $cudaVers=@($cudaVers | Sort-Object -Unique | Sort-Object -Property { $v=[string]$_; if($v -notmatch '\.'){ $v=$v+'.0' }; [version]$v } -Descending)
        foreach($cv in $cudaVers){ $availKeys+=('cuda'+$cv) }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-vulkan-x64.zip' }).Count -gt 0){ $availKeys+='vulkan' }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-rocm*' }).Count -gt 0){ $availKeys+='rocm' }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-sycl*' }).Count -gt 0){ $availKeys+='sycl' }
        if(@($rel.assets | Where-Object { [string]$_.name -like '*bin-win-cpu-x64.zip' }).Count -gt 0){ $availKeys+='cpu' }
        if($isLocalEntry){
            # A local build has no release assets - the stored engine files
            # decide which variant it is.
            $famE=Get-SgEngineFamilyOfFiles @($rel.Files)
            if($famE -eq 'cuda'){
                if(@($rel.Files) -contains 'cublas64_11.dll'){ $availKeys+='cuda11' } else { $availKeys+='cuda12' }
            } elseif($famE -ne '?'){ $availKeys+=$famE }
        }
        if($availKeys.Count -eq 0){
            [void]$log.Add(('ERROR: release '+$relTag+' has no Windows engine builds'))
            [System.Windows.Forms.MessageBox]::Show($g,'This release does not include any Windows engine builds. Choose another release or open the releases page to download manually.','Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        }
        $vIdx=$variant.SelectedIndex
        $primaryKey=''
        if($vIdx -le 0){ $r=& $resolveAuto $availKeys; $primaryKey=[string]$r[0] }
        else { $primaryKey=[string]$script:SgDlgKeys[$vIdx]; if($availKeys -notcontains $primaryKey){
            [void]$log.Add(('ERROR: '+$primaryKey+' not available in release '+$relTag))
            $availText=(($availKeys | ForEach-Object { & $variantLabelOf $_ }) -join ', ')
            [System.Windows.Forms.MessageBox]::Show($g,("The selected release does not include a build for {0}.`r`nThis release offers: {1}`r`nChoose another release or pick one of the available variants." -f (& $variantLabelOf $primaryKey),$availText),'Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        } }
        # Additional variants checked in 'ALSO MAKE AVAILABLE' - each installed
        # side by side into its own engines\<variant> folder next to the main
        # one, so several engines can coexist (switch via Hardware / Setup).
        $extras=@()
        foreach($k in $availKeys){
            $cb=$null
            if($null -ne $script:SgDlgExtras){ $cb=$script:SgDlgExtras[$k] }
            # v0.3.52 (audit HIGH): the check used to require $cb.Enabled, which
            # silently DROPPED the locked 'REQUIRED' CUDA extra (the dialog
            # force-checks it and disables it - Checked=true, Enabled=false).
            # The only other disabled box is the primary itself, which the
            # $k -ne $primaryKey test already excludes, so the collector now
            # reads Checked alone and the required cudart ships again.
            if($null -ne $cb -and $cb.Checked -and $k -ne $primaryKey){ $extras+=$k }
        }
        if($isLocalEntry){ $extras=@() }
        $enginesRoot=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines'
        # v0.3.50 (user request): the CPU and Vulkan engine builds are small
        # next to the multi-hundred-MB CUDA/ROCm packages - include them with
        # EVERY engine download (each into its own engines\<variant> folder)
        # so a fallback engine always exists, without the user having to know
        # to tick a box. Skipped when the release has no such package, when
        # the variant IS the primary choice or is already checked as an
        # extra, or when its folder already holds an engine (an outdated copy
        # can still be refreshed deliberately via the checkbox).
        $autoSmall=@()
        if(-not $isLocalEntry){
            foreach($kS in @('cpu','vulkan')){
                if($kS -eq $primaryKey -or $extras -contains $kS){ continue }
                if($availKeys -notcontains $kS){ [void]$log.Add(('Automatic CPU/Vulkan include: release '+$relTag+' has no '+$kS+' package - skipped')); continue }
                if(Test-Path -LiteralPath (Join-Path $enginesRoot ($kS+'\sd-cli.exe')) -PathType Leaf){ [void]$log.Add(('Automatic include skipped: the '+$kS+' variant is already installed in '+$enginesRoot+'\'+$kS)); continue }
                $autoSmall+=$kS
            }
            if($autoSmall.Count -gt 0){ [void]$log.Add(('CPU and Vulkan builds are small - included automatically: '+($autoSmall -join ', '))) }
        }
        $extras=@($extras)+$autoSmall
        $plan=@()
        $plan+=@{ Key=$primaryKey; Target=$engineBin; IsPrimary=$true }
        foreach($k in $extras){ $plan+=@{ Key=$k; Target=(Join-Path $enginesRoot $k); IsPrimary=$false } }
        # v0.3.46: LOCAL INSTALL / ROLLBACK - when the selected release is
        # one of the builds whose engine files are stored on this computer
        # (engines\cache-<commit>.zip), it is installed from that zip with
        # no download at all. Rolling back to a previous engine build is
        # then an instant, offline action.
        $useLocal=$false
        $localZip=''
        $selSha=[string](Get-SgEngineCommitFromTag $relTag)
        if($isLocalEntry){ $selSha=[string]$rel.Sha; $localZip=[string]$rel.ZipPath }
        if($selSha){
            $selSha=$selSha.ToLowerInvariant()
            if($localCaches.ContainsKey($selSha)){
                $localEntry=$localCaches[$selSha]
                $binNames=@(Get-ChildItem -LiteralPath $engineBin -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
                $famInst=Get-SgEngineFamilyOfFiles $binNames
                $famCache=Get-SgEngineFamilyOfFiles @($localEntry.Files)
                $famWant=Get-SgEngineFamilyOfKey $primaryKey
                # v0.3.50: the automatic CPU/Vulkan includes must NOT block the
                # instant local rollback - only extras the user ticked by hand
                # force the normal (downloading) path.
                if(@($extras | Where-Object { $autoSmall -notcontains $_ }).Count -gt 0){
                    [void]$log.Add('Extra engine variants are selected - they are not cached locally, so the normal download is used.')
                } elseif($famCache -eq '?' -or $famInst -eq '?' -or $famWant -eq '?'){
                    [void]$log.Add('The engine family of the local copy could not be determined - the normal download is used.')
                } elseif($famCache -ne $famInst -or $famCache -ne $famWant){
                    [void]$log.Add(('The local copy is a '+$famCache+' engine (installed: '+$famInst+', selected: '+$famWant+') - the normal download is used.'))
                } else {
                    $useLocal=$true
                    if(-not $localZip){ $localZip=[string]$localEntry.ZipPath }
                    [void]$log.Add(('Using the local engine copy (no download): '+$localZip))
                }
            }
        }
        if($useLocal -and $autoSmall.Count -gt 0){
            # v0.3.50: the local copy is ONE variant - the small extra
            # variants are not part of the stored zip. Keep the rollback
            # instant; nothing downloads.
            [void]$log.Add('Local engine copy: the small CPU/Vulkan extra variants are not part of the stored zip - skipped this time.')
            $plan=@($plan | Where-Object { $_.IsPrimary -or ($autoSmall -notcontains $_.Key) })
        }
        $assetFor={
            param($relIn,$keyIn)
            $pat=$(if($keyIn -like 'cuda*'){('bin-win-cuda'+$keyIn.Substring(4)+'-x64.zip')}elseif($keyIn -eq 'vulkan'){'bin-win-vulkan-x64.zip'}elseif($keyIn -eq 'rocm'){'bin-win-rocm'}elseif($keyIn -eq 'sycl'){'bin-win-sycl'}else{'bin-win-cpu-x64.zip'})
            $hits=@($relIn.assets | Where-Object { [string]$_.name -like ('*'+$pat+'*') } | Select-Object -First 1)
            if($hits.Count -gt 0){ return $hits[0] }
            return $null
        }
        $engineAssets=@{}
        if($isLocalEntry){
            # A local build is installed from the stored zip - there is no
            # release package to download.
            $engineAssets[$primaryKey]=@{ name=('local build '+$primaryKey); browser_download_url=''; size=0; digest=$null }
        } else {
        foreach($k in (@($plan | ForEach-Object { $_.Key }) | Sort-Object -Unique)){
            $hit=& $assetFor $rel $k
            if(-not $hit -or -not $hit.browser_download_url){
                [void]$log.Add(('ERROR: no '+$k+' package in release '+$relTag))
                [System.Windows.Forms.MessageBox]::Show($g,("This release does not include a Windows build for {0}.`r`nChoose another variant or open the releases page to download manually." -f (& $variantLabelOf $k)),'Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
                return
            }
            $engineAssets[$k]=$hit
        }
        }
        # CUDA runtime (cudart) is required for CUDA builds, in the matching
        # major version (cu12 files do not run a cu13 engine and vice versa).
        # Every selected CUDA variant gets it automatically (primary and
        # side-by-side extras alike).
        $cudartNeededMajors=@()
        foreach($p in $plan){
            if($p.Key -like 'cuda*'){
                $mj=$p.Key.Substring(4).Split('.')[0]
                if($cudartNeededMajors -notcontains $mj){ $cudartNeededMajors+=$mj }
            }
        }
        $cudartAssets=@{}
        foreach($mj in $cudartNeededMajors){
            $ca=@($rel.assets | Where-Object { [string]$_.name -like ('cudart-sd-bin-win-cu'+$mj+'*-x64.zip') } | Select-Object -First 1)
            if($ca){ $cudartAssets[$mj]=$ca[0] }
        }
        # v0.3.53: the pre-check covered only EXTRA variants - a release
        # with no cudart asset for the PRIMARY cuda variant blew up later
        # with a null dereference in the download loop (after staging).
        $missingCudartExtra=$false
        foreach($p in $plan){
            if($p.Key -like 'cuda*'){
                $mj=$p.Key.Substring(4).Split('.')[0]
                if(-not $cudartAssets.ContainsKey($mj)){ $missingCudartExtra=$true }
            }
        }
        if($missingCudartExtra){
            [void]$log.Add(('ERROR: no cudart package for a CUDA variant in release '+$relTag))
            [System.Windows.Forms.MessageBox]::Show($g,"This release has no CUDA runtime package for one of the CUDA variants you selected (primary or extra), and a fresh CUDA engine folder cannot start without it.`r`nPick a different variant combination and try again.",'Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        }
        # v0.3.46: the CUDA runtime rarely changes between engine releases
        # (it was byte-identical across the last three) and is the LARGER
        # half of the download (537 MB vs 394 MB for the engine itself).
        # When the release's cudart package has the SAME SHA-256 digest as
        # the one installed by a previous update (recorded in settings),
        # skip its download entirely - the copies already in bin are the
        # exact files this package would install.
        $cudartSkip=@{}
        foreach($mj in (@($cudartAssets.Keys) | Sort-Object)){
            $caS=$cudartAssets[$mj]
            $digS=[string]$caS.digest
            if($digS -match '^sha256:([0-9a-fA-F]{64})$'){ $digS=$Matches[1].ToLowerInvariant() } else { $digS='' }
            $keyS='CudartInstalled_'+$mj
            $namesS=@(([string]$script:Settings[$keyS+'Files']).Trim() -split ',' | Where-Object { $_ })
            $filesOk=($digS -and ([string]$script:Settings[$keyS]) -eq $digS -and $namesS.Count -gt 0)
            foreach($nS in $namesS){ if(-not (Test-Path -LiteralPath (Join-Path $engineBin $nS) -PathType Leaf)){ $filesOk=$false } }
            if($filesOk){
                $cudartSkip[$mj]=$true
                [void]$log.Add(('CUDA '+$mj+' runtime is already installed with the same digest - skipping its download'))
            }
        }
        # Models selected in the MODELS section - downloaded and installed
        # after the engine update succeeds. Sizes warn the user; the old
        # files are renamed (instant) or overwritten per the checkbox.
        $modelPlan=@()
        foreach($idx in @($modelsList.CheckedIndices)){ if($idx -lt $script:SgDlgModels.Count){ $modelPlan+=$script:SgDlgModels[$idx] } }
        $modelsTotal=0
        foreach($mi in $modelPlan){ if($mi.RemoteSize -gt 0){ $modelsTotal+=$mi.RemoteSize } }
        if($modelPlan.Count -gt 0){ [void]$log.Add(('Models to update: '+(($modelPlan | ForEach-Object { $_.Name }) -join ', ')+' ('+(Format-SgModelSize $modelsTotal)+' total)')) }
        # v0.3.53: models can live on a THIRD drive (neither temp nor engine).
        # The old math charged every model to temp AND the engine drive and
        # never checked the model's own destination drive at all.
        $modelsByDrive=@{}
        foreach($mi in $modelPlan){
            $destD=[string]$mi.LocalPath; if(-not $destD){ $destD=Join-Path $script:AppRoot ('models\'+$mi.Name) }
            try { $dRoot=([System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($destD))).TrimEnd('\').ToUpperInvariant() } catch { $dRoot=$sgBinRoot }
            if(-not $modelsByDrive.ContainsKey($dRoot)){ $modelsByDrive[$dRoot]=[int64]0 }
            if($mi.RemoteSize -gt 0){ $modelsByDrive[$dRoot]+=[int64]$mi.RemoteSize }
        }
        $modelsOnBin=[int64]0; if(-not [string]::IsNullOrEmpty($sgBinRoot) -and $modelsByDrive.ContainsKey($sgBinRoot)){ $modelsOnBin=$modelsByDrive[$sgBinRoot] }  # v0.3.57: null key crash if EnginePath is blank
        # Disk space pre-check: download + unpack + backup must fit, or the
        # install would fail halfway through replacing files.
        # v0.3.50 (user: 'the estimated space on the drives is very off, and
        # it says 2 different space on same drive'): the old 3x/4x
        # multipliers overstated, and when temp + engine share ONE drive the
        # dialog printed two different requirement numbers for that drive
        # (read as free space - 'is my CPU broken?'). Now: same drive -> ONE
        # combined figure (zip + unpack + installed files + backup ~ 3x);
        # different drives -> ~2x on temp (download + unpack) and ~2x on the
        # engine drive (new files + backup). The confirm dialog also shows
        # the ACTUAL free space next to the requirement.
        $sgTempRoot=([System.IO.Path]::GetPathRoot([System.IO.Path]::GetTempPath())).TrimEnd('\').ToUpperInvariant()
        # v0.3.57: guard - a blank EnginePath produced a NULL drive root and a hard
        # .ContainsKey(null) crash inside the engine update dialog (error log
        # 2026-12-03_1612). Empty root = no model estimate; the dialog keeps working.
        $sgBinRoot=''
        if(-not [string]::IsNullOrWhiteSpace($engineBin)){
            try { $sgBinRoot=([System.IO.Path]::GetPathRoot($engineBin)).TrimEnd('').ToUpperInvariant() } catch { $sgBinRoot='' }
        }
        $needBase=500MB
        $totalDl=0
        foreach($k in $engineAssets.Keys){ $totalDl+=[int64]$engineAssets[$k].size }
        foreach($mj in $cudartAssets.Keys){ if(-not $cudartSkip.ContainsKey($mj)){ $totalDl+=[int64]$cudartAssets[$mj].size } }
        if($sgTempRoot -eq $sgBinRoot){
            $needEngineTemp=$totalDl*3 + $needBase
            $needEngineBin=$needEngineTemp
        } else {
            $needEngineTemp=$totalDl*2 + $needBase
            $needEngineBin=$totalDl*2 + $needBase
        }
        if($useLocal){
            # v0.3.46: no download - the engine files come from the local
            # copy, which is unpacked (temp) and copied over bin.
            $localZipBytes=0
            try { $localZipBytes=(Get-Item -LiteralPath $localZip).Length } catch { $localZipBytes=0 }
            if($sgTempRoot -eq $sgBinRoot){
                $needEngineTemp=$localZipBytes*3 + $needBase
                $needEngineBin=$needEngineTemp
            } else {
                $needEngineTemp=$localZipBytes*2 + $needBase
                $needEngineBin=$localZipBytes + $needBase
            }
        }
        # v0.3.47 (user: 'big numbers'): a selected model is downloaded ONCE
        # into temp and copied ONCE onto its model drive. The old model is
        # only renamed (instant, no new blocks), so charging 2x on BOTH
        # drives was a pure overestimate - it doubled a 10 GB model to 20 GB
        # per drive. Count it once on each side.
        $needTemp=$needEngineTemp + $modelsTotal
        $needBin=$needEngineBin + $modelsOnBin
        $spaceBreakdown=$(if($modelsTotal -gt 0){
            ('Breakdown: engine ~{0} temp / ~{1} on the drive; selected models ~{2} temp / ~{2} on the drive. Old model files are renamed, not copied.' -f (Format-SgModelSize $needEngineTemp 1),(Format-SgModelSize $needEngineBin 1),(Format-SgModelSize $modelsTotal 1))
        } else {
            'Breakdown: engine files only - no model downloads are selected.'
        })
        try { $freeTemp=(New-Object System.IO.DriveInfo([System.IO.Path]::GetPathRoot([System.IO.Path]::GetTempPath()))).AvailableFreeSpace } catch { $freeTemp=[int64]::MaxValue }
            try { if(-not [string]::IsNullOrWhiteSpace([System.IO.Path]::GetPathRoot($engineBin))){ $freeBin=(New-Object System.IO.DriveInfo([System.IO.Path]::GetPathRoot($engineBin))).AvailableFreeSpace } } catch { $freeBin=[int64]::MaxValue }
        # v0.3.53: models on a third drive need space on THAT drive too.
        foreach($kvM in $modelsByDrive.GetEnumerator()){
            if($kvM.Key -eq $sgBinRoot -or $kvM.Key -eq $sgTempRoot){ continue }
            try { $freeM=(New-Object System.IO.DriveInfo($kvM.Key)).AvailableFreeSpace } catch { $freeM=[int64]::MaxValue }
            if($freeM -lt $kvM.Value){
                [void]$log.Add(('ERROR: insufficient disk space on '+$kvM.Key+' (free '+(Format-SgModelSize $freeM 1)+', selected models need ~'+(Format-SgModelSize $kvM.Value 1)+')'))
                [System.Windows.Forms.MessageBox]::Show($g,("Not enough free disk space on {0} for the selected models.`r`n`r`nNeeded: about {1} - available: {2}." -f $kvM.Key,(Format-SgModelSize $kvM.Value 1),(Format-SgModelSize $freeM 1)),'Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
                return
            }
        }
        if($freeTemp -lt $needTemp -or $freeBin -lt $needBin){
            [void]$log.Add(('ERROR: insufficient disk space (temp free '+(Format-SgModelSize $freeTemp 1)+', engine-drive free '+(Format-SgModelSize $freeBin 1)+', need ~'+(Format-SgModelSize $needTemp 1)+' and ~'+(Format-SgModelSize $needBin 1)+')'))
            [System.Windows.Forms.MessageBox]::Show($g,("Not enough free disk space for the engine update.`r`n`r`nNeeded: about {0} on the temp drive ({1}) and {2} on {3}`r`nAvailable: {4} and {5}`r`n`r`n{6}`r`n`r`nFree up some space (or install fewer variants) and try again." -f (Format-SgModelSize $needTemp 1),[System.IO.Path]::GetPathRoot([System.IO.Path]::GetTempPath()).TrimEnd('\'),(Format-SgModelSize $needBin 1),[System.IO.Path]::GetPathRoot($engineBin).TrimEnd('\'),(Format-SgModelSize $freeTemp 1),(Format-SgModelSize $freeBin 1),$spaceBreakdown),'Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        }
        $busy=@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue)
        if($busy.Count -gt 0){ [System.Windows.Forms.MessageBox]::Show($g,'sd-cli or sd-server is currently running. Wait for it to finish and try again.','Engine update',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null; return }
        # Accidental-reinstall guard: when the engine is ALREADY up to date and
        # no model update is selected, installing would just re-download the
        # same files (user: do not waste time and bandwidth by accident). Ask
        # for a deliberate confirmation instead, with the download size shown.
        if($upToDate -and $modelPlan.Count -eq 0){
            $extrasNote=''
            if(@($plan | Where-Object { -not $_.IsPrimary }).Count -gt 0){ $extrasNote=' Only the extra engine variants would be newly installed; the main engine files would be downloaded again.' }
            $dupName=$(if($installedTag){$installedTag}else{$installedCommit})
            $dupQuestion=$(if($useLocal){'Reinstall it from the local copy (no download)?'}else{('Download about '+[math]::Round($totalDl/1MB)+' MB again anyway?')})
            $dupText=('Everything is already up to date (engine '+$dupName+' is in release '+$relTag+').'+$extrasNote+"`r`n`r`n"+$dupQuestion)
            $dupAnswer=[System.Windows.Forms.MessageBox]::Show($g,$dupText,'Already up to date',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
            if($dupAnswer -ne [System.Windows.Forms.DialogResult]::Yes){ [void]$log.Add('Reinstall cancelled at the up-to-date guard'); return }
        }
        # v0.3.50 (user: 'very difficult to read, and its kinda repeating
        # itself 3 times or more'): the confirm dialog said the same things
        # TWICE - a per-variant plan AND a per-file download list, model
        # sizes in two lists, disk space in two lines, backups in two
        # sentences. One line per topic now: plan, models, download total,
        # backups, disk space, time.
        $planText=''
        foreach($p in $plan){
            $plName=(([string](& $variantLabelOf $p.Key)).TrimEnd())
            $plDest=$(if($p.IsPrimary){'  ->  replaces the current engine'}else{'  ->  '+$p.Target})
            $planText+=(('  '+$plName+$plDest+"`r`n"))
        }
        $modelText=''
        foreach($mi in @($modelPlan)){
            $localBytes=[int64]0
            $localAvailable=[int64]::TryParse([string]$mi.LocalSize,[System.Globalization.NumberStyles]::Integer,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$localBytes) -and $localBytes -gt 0
            $modelText+=(('  '+$mi.Name+'  ('+(Format-SgModelSize $mi.RemoteSize)+' download'+$(if($localAvailable){'; current file '+(Format-SgModelSize $localBytes)}else{'; new install'})+')')+"`r`n")
        }
        if($modelPlan.Count -eq 0){ $modelText='  (no model downloads selected)'+"`r`n" }
        $timeText='depends on your connection'
        if($measuredSpeed -le 0 -and $modelsTotal -gt 0){
            # v0.2.3: the user is about to download - this is the ONE moment
            # where measuring the speed (6 MB range request) is worth it.
            $probeUrl=''
            foreach($mi in $modelPlan){ if($mi.RemoteUrl){ $probeUrl=[string]$mi.RemoteUrl; break } }
            if($probeUrl){ $measuredSpeed=Get-SgDownloadSpeedEstimate $probeUrl }
        }
        if($measuredSpeed -gt 0 -and $modelsTotal -gt 0){ $timeText='about '+[math]::Round(($modelsTotal/1MB)/$measuredSpeed/60,0)+' minutes for the models at your measured speed ('+[math]::Round($measuredSpeed,1)+' MB/s)' }
        # ONE download line instead of a per-file list - the plan above
        # already names every package, the sizes add up to one total. The
        # automatic fallback builds still get their own sizes spelled out
        # (user: so it is obvious they are a few dozen MB, not 100 GB).
        $engineDlTotal=[int64]0
        foreach($k in $engineAssets.Keys){ $engineDlTotal+=[int64]$engineAssets[$k].size }
        foreach($mj in $cudartAssets.Keys){ if(-not $cudartSkip.ContainsKey($mj)){ $engineDlTotal+=[int64]$cudartAssets[$mj].size } }
        if($useLocal){
            # v0.3.46: this build is stored on this computer - it is
            # installed from that local copy, nothing is downloaded.
            $dlLine='none for the engine - installed from the local copy ('+[System.IO.Path]::GetFileName($localZip)+', '+[math]::Round($localZipBytes/1MB)+' MB on disk)'
        } else {
            $dlLine='~'+(Format-SgModelSize $engineDlTotal 1)+' engine incl. CUDA runtime'
            if($autoSmall.Count -gt 0){
                $autoTotal=[int64]0; $autoParts=@()
                foreach($kA in $autoSmall){ if($engineAssets.ContainsKey($kA)){ $autoTotal+=[int64]$engineAssets[$kA].size; $autoParts+=((([string](& $variantLabelOf $kA)).Trim())+' '+[math]::Round($engineAssets[$kA].size/1MB)+' MB') } }
                $dlLine+=('  (automatic fallbacks included: '+($autoParts -join ' + ')+' = '+[math]::Round($autoTotal/1MB)+' MB total)')
            }
        }
        if($modelsTotal -gt 0){ $dlLine+=(' + ~'+(Format-SgModelSize $modelsTotal 1)+' models') }
        $backupZip=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) ('engine-backup-'+$stamp+'.zip')
        $backupText='engine -> engine-backup-<created at install start>.zip (compressed, newest 3 kept)'
        if($modelPlan.Count -gt 0){
            $backupText+='; old model files -> <name>.old-<time> (instant renames, newest 3 kept)'+$(if(-not $modelBackupCheck.Checked){' - OFF, old files are overwritten'})
        }
        # v0.3.50: space line says what is NEEDED and shows the real free
        # space next to it; one figure when temp + engine share a drive.
        if($sgTempRoot -eq $sgBinRoot){
            $spaceText=('~{0} free needed on {1} (free now: {2})' -f (Format-SgModelSize $needTemp 1),$sgTempRoot,(Format-SgModelSize $freeTemp 1))
        } else {
            $spaceText=('~{0} on {1} and ~{2} on {3} (free now: {4} / {5})' -f (Format-SgModelSize $needTemp 1),$sgTempRoot,(Format-SgModelSize $needBin 1),$sgBinRoot,(Format-SgModelSize $freeTemp 1),(Format-SgModelSize $freeBin 1))
        }
        $answer=[System.Windows.Forms.MessageBox]::Show($g,(('Ready to install:'+"`r`n`r`n"+'Release: {0}'+"`r`n"+'Engine plan:'+"`r`n"+'{1}Models:'+"`r`n"+'{2}Download: {3}'+"`r`n"+'Backups: {4}'+"`r`n"+'Disk space: {5}'+"`r`n"+'Model download time: {6}'+"`r`n`r`n"+'The window stays responsive during the install (progress and Cancel stay live; the dialog is locked at its size while the install runs).'+"`r`n`r`n"+'Install now?') -f $relTag,$planText,$modelText,$dlLine,$backupText,$spaceText,$timeText),'Install engine & model update',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Question)
        if($answer -ne [System.Windows.Forms.DialogResult]::Yes){ return }
        # v0.3.45: the stamp is taken when the INSTALL starts, not when the
        # dialog was opened - a dialog left open otherwise produces backup
        # names older than already-existing ones (the prune could delete the
        # fresh backup), and repeated installs from one dialog session would
        # share one backup/model-backup name.
        $stamp=Get-Date -Format 'yyyyMMdd_HHmmss'
        $backupZip=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) ('engine-backup-'+$stamp+'.zip')
        $backupDir=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) ('engine-backup-'+$stamp)
        $oldProgress=$ProgressPreference; $ProgressPreference='SilentlyContinue'
        $tempRoot=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Engine-Update-'+[guid]::NewGuid().ToString('N'))
        # v0.3.45 (bugfix): $movedExtras MUST exist before the try starts - the
        # catch block iterates it. It used to be initialized only after the
        # downloads, so a cancel/failure during a download reached the catch
        # with $movedExtras undefined; @($null) is a ONE-element array holding
        # null, so the restore loop ran once and threw 'Cannot index into a
        # null array' on every mid-download cancel (crash dialog after Cancel).
        $movedExtras=@()
        # v0.3.46: names of engine files copied into bin during the install
        # (primary variant + its CUDA runtime). The catch uses this to remove
        # NEW files that were not part of the backup, so a rollback does not
        # leave a mixed old/new engine in bin (deferred item b).
        $installedNames=@()
        # v0.3.46: the file names present in bin BEFORE the install. A file
        # that was already there and did not change is not part of the
        # backup (it does not need one) - so a rollback must not treat it
        # as a leftover of the failed release and delete it.
        $preBinNames=@(Get-ChildItem -LiteralPath $engineBin -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        try {
            $script:SgEngineUpdateBusy=$true; $script:SgEngineUpdateCancel=$false
            $cancelCheck={ if($script:SgEngineUpdateCancel){ throw 'Engine update cancelled by user.' } }
            $g.Cursor='WaitCursor'; $installBtn.Enabled=$false; $pageBtn.Enabled=$false
            $closeBtn.Enabled=$true; Set-SgButtonText $closeBtn 'Cancel install'; $busyBar.Visible=$true
            # v0.3.50 (user: resizing during the install paused the download,
            # and shrinking the height could hide the progress bar): freeze
            # the dialog at the design size while the install runs. A drag
            # would enter a modal sizing loop that stops the DoEvents pump,
            # so the download stalls for as long as the drag lasts - and at
            # the reduced minimum height the bar at y=710 falls below the
            # client edge. A locked size rules out both.
            # v0.3.50 follow-up (user: locked size still let them GRAB the
            # edge, and the grab alone entered the sizing loop and paused
            # the download): Windows starts its sizing modal loop based on
            # the border style, not on Min/Max - so the sizing border must
            # disappear entirely. FixedDialog has no sizing border: nothing
            # to grab, no loop, no pause. Min/Max stays as belt and braces.
            try { $g.Size=New-Object System.Drawing.Size(800,768); $g.MinimumSize=$g.Size; $g.MaximumSize=$g.Size; $g.FormBorderStyle='FixedDialog' } catch {}
            # v0.3.45: the pumped install processes clicks - everything that
            # could re-enter the engine swap is disabled until it finishes.
            $restoreBtn.Enabled=$false; $repairBtn.Enabled=$false; $releaseList.Enabled=$false; $variant.Enabled=$false; $modelBackupCheck.Enabled=$false; $modelsOnlyBtn.Enabled=$false; $precCombo.Enabled=$false; $modelsList.Enabled=$false
            foreach($kX in @($script:SgDlgConcrete)){ $cbX=$script:SgDlgExtras[$kX]; if($cbX){ $cbX.Enabled=$false } }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $engineFiles=@{}
            $dlKeys=@($plan | ForEach-Object { $_.Key }) | Sort-Object -Unique
            $cudartMajors=@($cudartAssets.Keys) | Sort-Object
            if($useLocal){ $dlKeys=@(); $cudartMajors=@() }
            $dlTotal=$dlKeys.Count + $cudartMajors.Count
            $dlIndex=0
            foreach($k in $dlKeys){
                $a=$engineAssets[$k]; $dlIndex++
                $status.Text=('Downloading '+(& $variantLabelOf $k)+': '+$a.name+' ('+[math]::Round($a.size/1MB)+' MB) ['+$dlIndex+'/'+$dlTotal+']...')
                [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                [void]$log.Add(('Downloading '+$a.browser_download_url))
                New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
                $zipPath=Join-Path $tempRoot ($k+'.zip')
                $statusBase=('Downloading '+$a.name)
                [void](Save-SgWebFile ([string]$a.browser_download_url) $zipPath 3600 {
                    param($bytesR,$totalR,$mbpsR)
                    $etaR=''; if($mbpsR -gt 0.01 -and $totalR -gt 0){ $etaR=' - about '+(Format-SgEta ((($totalR-$bytesR)/1MB)/$mbpsR))+' left' }
                    $status.Text=($statusBase+': '+[math]::Round($bytesR/1MB,1)+' MB'+$(if($totalR -gt 0){' of '+[math]::Round($totalR/1MB,0)+' MB'})+$etaR)
                    [System.Windows.Forms.Application]::DoEvents()
                    return [bool]$script:SgEngineUpdateCancel
                })
                if(-not (Test-Path -LiteralPath $zipPath -PathType Leaf) -or (Get-Item -LiteralPath $zipPath).Length -le 0){ throw ('The '+$k+' download did not produce a file. Nothing has been changed.') }
                # v0.3.54 (audit D-4, MiMo HIGH): engine zips fail closed - a missing
                # GitHub digest aborts the install instead of silently accepting an unverified archive.
                Test-SgZipDigest $zipPath $a -RequireDigest
                [void]$log.Add(($k+' download ok ('+[math]::Round((Get-Item -LiteralPath $zipPath).Length/1MB)+' MB)'))
                $status.Text=('Verifying and unpacking '+(& $variantLabelOf $k)+'...')
                [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                $archive=[System.IO.Compression.ZipFile]::OpenRead($zipPath)
                try {
                    $relEntry=@($archive.Entries | Where-Object { [string]$_.FullName -match '(^|/)sd-cli\.exe$' } | Select-Object -First 1)
                    if(-not $relEntry){ throw ('The '+$k+' package does not contain sd-cli.exe. Nothing has been changed.') }
                    $entryDir=[System.IO.Path]::GetDirectoryName([string]$relEntry.FullName)
                } finally { $archive.Dispose() }
                $stageK=Join-Path $tempRoot ('stage-'+$k)
                [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath,$stageK)
                $srcK=$stageK; if(-not [string]::IsNullOrWhiteSpace($entryDir)){ $srcK=Join-Path $stageK ($entryDir -replace '/','\') }
                $filesK=@(Get-ChildItem -LiteralPath $srcK -Recurse -File | ForEach-Object { $_.FullName })
                if($filesK.Count -eq 0){ throw ('The '+$k+' package unpacked to no files. Nothing has been changed.') }
                $engineFiles[$k]=$filesK
            }
            $cudartFilesByMaj=@{}
            foreach($mj in $cudartMajors){
                if($cudartSkip.ContainsKey($mj)){
                    # Already installed with the same digest: reuse the files
                    # in bin (used for extra-variant installs and the cache
                    # zip; the primary engine folder keeps them untouched).
                    $cudartFilesByMaj[$mj]=@((([string]$script:Settings['CudartInstalled_'+$mj+'Files']).Trim() -split ',') | Where-Object { $_ } | ForEach-Object { Join-Path $engineBin $_ })
                    continue
                }
                $ca=$cudartAssets[$mj]; $dlIndex++
                $status.Text=('Downloading the CUDA '+$mj+' runtime: '+$ca.name+' ('+[math]::Round($ca.size/1MB)+' MB) ['+$dlIndex+'/'+$dlTotal+']...')
                [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                [void]$log.Add(('Downloading '+$ca.browser_download_url))
                $cudartZip=Join-Path $tempRoot ('cudart-cu'+$mj+'.zip')
                $statusBase=('Downloading the CUDA '+$mj+' runtime')
                [void](Save-SgWebFile ([string]$ca.browser_download_url) $cudartZip 3600 {
                    param($bytesR,$totalR,$mbpsR)
                    $etaR=''; if($mbpsR -gt 0.01 -and $totalR -gt 0){ $etaR=' - about '+(Format-SgEta ((($totalR-$bytesR)/1MB)/$mbpsR))+' left' }
                    $status.Text=($statusBase+': '+[math]::Round($bytesR/1MB,1)+' MB'+$(if($totalR -gt 0){' of '+[math]::Round($totalR/1MB,0)+' MB'})+$etaR)
                    [System.Windows.Forms.Application]::DoEvents()
                    return [bool]$script:SgEngineUpdateCancel
                })
                if(-not (Test-Path -LiteralPath $cudartZip -PathType Leaf) -or (Get-Item -LiteralPath $cudartZip).Length -le 0){ throw 'The CUDA runtime download did not produce a file. Nothing has been changed.' }
                # v0.3.54 (audit D-4, MiMo HIGH): same fail-closed rule for the CUDA runtime zips.
                Test-SgZipDigest $cudartZip $ca -RequireDigest
                [void]$log.Add(('CUDA '+$mj+' runtime download ok ('+[math]::Round((Get-Item -LiteralPath $cudartZip).Length/1MB)+' MB)'))
                $stageC=Join-Path $tempRoot ('stage-cudart-'+$mj)
                [System.IO.Compression.ZipFile]::ExtractToDirectory($cudartZip,$stageC)
                $cudartFilesByMaj[$mj]=@(Get-ChildItem -LiteralPath $stageC -Recurse -File | ForEach-Object { $_.FullName })
            }
            if($useLocal){
                # Stage the engine files straight from the local cache zip.
                $status.Text='Installing from the local engine copy (no download)...'
                [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                $stageL=Join-Path $tempRoot 'stage-local'
                try { [System.IO.Compression.ZipFile]::ExtractToDirectory($localZip,$stageL) } catch { throw ('The local engine copy could not be unpacked: '+$_.Exception.Message) }
                $staged=@(Get-ChildItem -LiteralPath $stageL -Recurse -File | Where-Object { [string]$_.Name -ne 'manifest.txt' } | ForEach-Object { $_.FullName })
                if($staged.Count -eq 0){ throw 'The local engine copy is empty. Nothing has been changed.' }
                $engineFiles[$primaryKey]=$staged
                foreach($mj in (@($cudartAssets.Keys) | Sort-Object)){
                    # The CUDA runtime is not part of the local copy (it
                    # changes rarely and already lives in bin) - keep what
                    # is installed, do not download it again.
                    $cudartSkip[$mj]=$true
                    $cudartFilesByMaj[$mj]=@((([string]$script:Settings['CudartInstalled_'+$mj+'Files']).Trim() -split ',') | Where-Object { $_ } | ForEach-Object { Join-Path $engineBin $_ })
                }
                [void]$log.Add(('Staged '+$staged.Count+' engine files from the local copy.'))
            }
            # The download took minutes: re-check that no engine process has
            # appeared, otherwise replacing its files would fail or corrupt it.
            $busyNow=@(Get-Process -Name 'sd-cli','sd-server' -ErrorAction SilentlyContinue)
            if($busyNow.Count -gt 0){ throw 'sd-cli or sd-server started while the download was running. Nothing has been changed - try again when no engine process is running.' }
            $status.Text='Backing up the current engine files (compressing)...'
            [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
            [void]$log.Add(('Backup archive: '+$backupZip))
            $primaryPlan=@($plan | Where-Object { $_.IsPrimary })[0]
            $movedExtras=@()
            Add-Type -AssemblyName System.IO.Compression
            $replaced=@()
            $unchanged=@()
            $backupArchive=[System.IO.Compression.ZipFile]::Open($backupZip,[System.IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach($src in @($engineFiles[$primaryPlan.Key])){
                    $name=[System.IO.Path]::GetFileName($src); $dest=Join-Path $engineBin $name
                    $status.Text=('Backing up '+$name+'...'); [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                    if(Test-Path -LiteralPath $dest -PathType Leaf){
                        # v0.3.46: only the files that REALLY change need a
                        # backup. A file that is byte-identical to the new
                        # one is left alone - a rollback simply keeps the
                        # copy that is already in bin.
                        if(Test-SgFilesIdentical $src $dest){ $unchanged+=$name; continue }
                        # Zip via stream copy (CreateEntryFromFile is not
                        # available on every .NET/PowerShell 5.1 setup). Files
                        # larger than 8 MB get a 4 MB sample from the MIDDLE
                        # of the file compressed first: DLL headers at the
                        # start compress far better than the code bulk and
                        # would mislead a start sample. If the middle sample
                        # barely shrinks (>= 0.95), the file is stored
                        # uncompressed - no time wasted on incompressible
                        # machine code (e.g. ggml-cuda.dll: 4% whole-file
                        # gain). Small gains on huge files are still taken
                        # (cublasLt: 29% = ~186 MB).
                        $level=[System.IO.Compression.CompressionLevel]::Optimal
                        $fiB=Get-Item -LiteralPath $dest
                        if($fiB.Length -gt 8MB){
                            $fsS=[System.IO.File]::OpenRead($dest)
                            try {
                                $sampleBytes=4MB
                                $offS=[int][math]::Max(0,(($fsS.Length/2)-($sampleBytes/2)))
                                [void]$fsS.Seek($offS,[System.IO.SeekOrigin]::Begin)
                                $bufS=New-Object byte[] $sampleBytes
                                $readS=$fsS.Read($bufS,0,$sampleBytes)
                                $msS=New-Object System.IO.MemoryStream
                                try {
                                    $dsS=New-Object System.IO.Compression.DeflateStream($msS,[System.IO.Compression.CompressionLevel]::Optimal,$true)
                                    try { $dsS.Write($bufS,0,$readS) } finally { $dsS.Dispose() }
                                    if(($msS.Length / [double]$readS) -ge 0.95){ $level=[System.IO.Compression.CompressionLevel]::NoCompression }
                                } finally { $msS.Dispose() }
                            } finally { $fsS.Dispose() }
                        }
                        $entry=$backupArchive.CreateEntry($name,$level)
                        $es=$entry.Open()
                        try { $fs=[System.IO.File]::OpenRead($dest); try { $fs.CopyTo($es) } finally { $fs.Dispose() } } finally { $es.Dispose() }
                        $replaced+=$name
                    }
                }
            } finally { $backupArchive.Dispose() }
            [void]$log.Add(('Backed up '+$replaced.Count+' files, '+[math]::Round((Get-Item -LiteralPath $backupZip).Length/1MB)+' MB compressed: '+(($replaced | Sort-Object) -join ', ')))
            if($unchanged.Count -gt 0){ [void]$log.Add(('Skipped '+$unchanged.Count+' unchanged files (identical to the new ones): '+(($unchanged | Sort-Object) -join ', '))) }
            if($replaced.Count -eq 0){
                # v0.3.50 fix (same fresh install): there was no previous
                # engine, so the backup archive came out as a junk 22-byte
                # empty zip. Nothing to restore from anyway - delete it.
                try { Remove-Item -LiteralPath $backupZip -Force -ErrorAction Stop; [void]$log.Add('Fresh install - no previous engine files to back up, empty backup archive removed') } catch { [void]$log.Add(('WARNING: could not remove the empty backup archive: '+$_.Exception.Message)) }
            }
            # Keep at most 3 engine backups: delete the oldest beyond that.
            $backupParent=[System.IO.Path]::GetDirectoryName($engineBin)
            $oldBackups=@(Get-ChildItem -LiteralPath $backupParent -File -Filter 'engine-backup-*.zip' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike 'engine-backup-cudart-*' } | Sort-Object -Property Name -Descending)
            $oldBackups+=@(Get-ChildItem -LiteralPath $backupParent -Directory -Filter 'engine-backup-*' -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
            for($bi=3; $bi -lt $oldBackups.Count; $bi++){
                try { Remove-Item -LiteralPath $oldBackups[$bi].FullName -Recurse -Force -ErrorAction Stop; [void]$log.Add(('Deleted old engine backup beyond the limit of 3: '+$oldBackups[$bi].Name)) } catch { [void]$log.Add(('Could not delete old engine backup '+$oldBackups[$bi].Name+': '+$_.Exception.Message)) }
            }
            # v0.3.46: the CUDA runtime keeps its OWN backup and only ONE of
            # them is kept - it is 750 MB and it changes very rarely, so
            # storing a copy in every engine backup would waste gigabytes.
            $oldCudartBk=@(Get-ChildItem -LiteralPath $backupParent -File -Filter 'engine-backup-cudart-*.zip' -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
            for($ci=1; $ci -lt $oldCudartBk.Count; $ci++){
                try { Remove-Item -LiteralPath $oldCudartBk[$ci].FullName -Force -ErrorAction Stop; [void]$log.Add(('Deleted an older CUDA runtime backup (only one is kept): '+$oldCudartBk[$ci].Name)) } catch { [void]$log.Add(('Could not delete the old CUDA runtime backup '+$oldCudartBk[$ci].Name+': '+$_.Exception.Message)) }
            }
            # Install every target: the primary replaces the current engine, the
            # extras land in their own engines\<variant> folders (a previous
            # extra folder of the same variant is moved aside to *.old-<time>).
            # v0.3.46: the CUDA runtime gets its OWN backup, and only ONE
            # such backup is kept (it is ~750 MB and barely ever changes).
            # It is written just before the runtime files are replaced.
            $cudartBackupZip=''
            $cudartToReplace=@()
            foreach($mj in (@($cudartAssets.Keys) | Sort-Object)){
                if($cudartSkip.ContainsKey($mj)){ continue }
                if(-not $cudartFilesByMaj.ContainsKey($mj)){ continue }
                foreach($cf in $cudartFilesByMaj[$mj]){
                    $cfd=Join-Path $engineBin ([System.IO.Path]::GetFileName($cf))
                    if(Test-Path -LiteralPath $cfd -PathType Leaf){ $cudartToReplace+=$cfd }
                }
            }
            if($cudartToReplace.Count -gt 0){
                try {
                    $cudartBackupZip=Join-Path $backupParent ('engine-backup-cudart-'+$stamp+'.zip')
                    $cbAr=[System.IO.Compression.ZipFile]::Open($cudartBackupZip,[System.IO.Compression.ZipArchiveMode]::Create)
                    try {
                        foreach($cf in $cudartToReplace){
                            $cbEntry=$cbAr.CreateEntry([System.IO.Path]::GetFileName($cf),[System.IO.Compression.CompressionLevel]::Fastest)
                            $cbEs=$cbEntry.Open()
                            try { $cbFs=[System.IO.File]::OpenRead($cf); try { $cbFs.CopyTo($cbEs) } finally { $cbFs.Dispose() } } finally { $cbEs.Dispose() }
                        }
                    } finally { $cbAr.Dispose() }
                    [void]$log.Add(('CUDA runtime backup: '+$cudartBackupZip+' ('+$cudartToReplace.Count+' files)'))
                } catch { [void]$log.Add(('WARNING: could not back up the CUDA runtime: '+$_.Exception.Message)) }
            }
            # v0.3.50 fix (fresh install, error log 20261130_213706): on a
            # FIRST SETUP the bin folder does not exist yet (missing engine
            # is normal) - the staged <name>.sgnew copy then died with 'part
            # of the path was not found' and the whole update aborted after
            # the downloads had already finished. Create the folder first.
            try { New-Item -ItemType Directory -Path $engineBin -Force | Out-Null } catch { throw ('Could not create the engine folder '+$engineBin+': '+$_.Exception.Message) }
            foreach($p in $plan){
                $filesP=@($engineFiles[$p.Key])
                if($p.Key -like 'cuda*'){
                    $mjP=$p.Key.Substring(4).Split('.')[0]
                    if($cudartFilesByMaj.ContainsKey($mjP)){
                        # v0.3.46: with the cudart skip, the primary folder
                        # already holds the identical runtime files - do not
                        # copy them onto themselves. Extra folders still get
                        # their copies (from the installed files in bin).
                        if(-not ($p.IsPrimary -and $cudartSkip.ContainsKey($mjP))){ $filesP=@($filesP)+@($cudartFilesByMaj[$mjP]) }
                    }
                }
                if($p.IsPrimary){
                    $status.Text='Replacing the engine files...'
                    [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                    foreach($src in $filesP){
                        $nameP=[System.IO.Path]::GetFileName($src); $destP=Join-Path $engineBin $nameP
                        $status.Text=('Replacing engine file '+$nameP+'...'); [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                        # v0.3.46 (deferred item c): per-file staging swap.
                        # The staged copy lands as <name>.sgnew first; only
                        # after the FULL copy succeeded is the old file
                        # removed and the .sgnew renamed into place. A failed
                        # copy or a mid-copy cancel leaves the old file
                        # untouched - the engine is never half-written.
                        $newP=$destP+'.sgnew'
                        try { Copy-Item -LiteralPath $src -Destination $newP -Force } catch { try { Remove-Item -LiteralPath $newP -Force -ErrorAction SilentlyContinue } catch {}; throw }
                        if((Get-Item -LiteralPath $newP).Length -ne (Get-Item -LiteralPath $src).Length){ try { Remove-Item -LiteralPath $newP -Force } catch {}; throw ('Staged copy of '+$nameP+' is truncated - engine files were NOT replaced.') }
                        if(Test-Path -LiteralPath $destP -PathType Leaf){ Remove-Item -LiteralPath $destP -Force }
                        Move-Item -LiteralPath $newP -Destination $destP -Force
                        if(-not ($installedNames -contains $nameP)){ $installedNames+=$nameP }
                    }
                } else {
                    $status.Text=('Installing extra '+(& $variantLabelOf $p.Key)+'...')
                    [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                    if(Test-Path -LiteralPath $p.Target -PathType Container){
                        $oldTarget=Join-Path ([System.IO.Path]::GetDirectoryName($p.Target)) (($p.Key)+'.old-'+$stamp)
                        Move-Item -LiteralPath $p.Target -Destination $oldTarget -Force
                        $movedExtras+=,@([string]$p.Target,[string]$oldTarget)
                        [void]$log.Add(('Previous extra folder moved aside: '+$p.Target+' -> '+$oldTarget))
                    }
                    New-Item -ItemType Directory -Path $p.Target -Force | Out-Null
                    foreach($src in $filesP){
                        $status.Text=('Installing '+[System.IO.Path]::GetFileName($src)+'...'); [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                        Copy-Item -LiteralPath $src -Destination (Join-Path $p.Target ([System.IO.Path]::GetFileName($src))) -Force
                    }
                    [void]$log.Add(('Installed extra variant '+$p.Key+' into '+$p.Target))
                }
            }
            # v0.3.45: prune moved-aside extra variant folders (*.old-<stamp>)
            # to the newest 2 - they are several hundred MB each.
            $oldExtraDirs=@(Get-ChildItem -LiteralPath ([System.IO.Path]::GetDirectoryName($engineBin)) -Directory -Filter '*.old-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            for($ei=2; $ei -lt $oldExtraDirs.Count; $ei++){ try { Remove-Item -LiteralPath $oldExtraDirs[$ei].FullName -Recurse -Force -ErrorAction Stop; [void]$log.Add(('Deleted old extra engine folder beyond the limit of 2: '+$oldExtraDirs[$ei].Name)) } catch { [void]$log.Add(('Could not delete old extra engine folder '+$oldExtraDirs[$ei].Name+': '+$_.Exception.Message)) } }
            # Verify the new engine actually starts BEFORE declaring success:
            # no version output means missing DLLs or a broken exe - restore.
            $status.Text='Checking that the new engine starts...'
            [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
            $newOut=Get-SgEngineVersionOutput $enginePath
            if([string]::IsNullOrWhiteSpace($newOut)){ throw 'The new engine files were copied, but sd-cli.exe does not start (no version output). The previous engine files will be restored.' }
            $newCommit=''
            if($newOut -match 'commit\s+([0-9a-fA-F]{6,40})'){ $newCommit=$Matches[1].ToLowerInvariant() }
            $newTag=Get-SgEngineTagForCommit $newCommit $tagMap
            if($newCommit){
                # v0.3.46: remember which release is installed, so the
                # updater can name it (master-XXXX-XXXXXXX) later on -
                # even when it is too old for GitHub's release list.
                try {
                    $ibRoot=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines'
                    New-Item -ItemType Directory -Path $ibRoot -Force | Out-Null
                    $ibFile=Join-Path $ibRoot 'installed-build.txt'
                    Set-Content -LiteralPath $ibFile -Value ("tag="+[string]$relTag+"`r`n"+"build="+[string]$newCommit+"`r`n"+"saved="+[datetime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss')) -Encoding UTF8
                    [void]$log.Add(('Installed build tag: '+[string]$relTag))
                } catch { [void]$log.Add(('WARNING: could not record the installed build tag: '+$_.Exception.Message)) }
            }
            [void]$log.Add(('New engine version output: '+$newOut))
            # v0.3.46: record the installed cudart packages (digest + file
            # names) so the NEXT update can skip the cudart download when the
            # release ships the same package again. Done after the engine was
            # verified so a failed install never records a false claim.
            try {
                foreach($mj in (@($cudartAssets.Keys))){
                    if($cudartSkip.ContainsKey($mj) -or -not $cudartFilesByMaj.ContainsKey($mj)){ continue }
                    $digR=[string]$cudartAssets[$mj].digest
                    if($digR -match '^sha256:([0-9a-fA-F]{64})$'){
                        $script:Settings['CudartInstalled_'+$mj]=$Matches[1].ToLowerInvariant()
                        $script:Settings['CudartInstalled_'+$mj+'Files']=((@($cudartFilesByMaj[$mj]) | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join ',')
                    }
                }
                Save-Settings | Out-Null
            } catch { [void]$log.Add(('WARNING: could not record the CUDA runtime digest: '+$_.Exception.Message)) }
            # v0.3.3: keep a per-commit copy of the installed engine files as ONE
            # zip (engines\cache-<commit>.zip) so a LOST FILE can later be
            # repaired locally with zero download (a GitHub release only offers
            # the whole ~437 MB zip per variant). Machine-code DLLs compress
            # poorly: files > 8 MB are stored with Fastest, small files Optimal.
            if($newCommit -and -not $useLocal){
                try {
                    $cacheRoot=Join-Path ([System.IO.Path]::GetDirectoryName($engineBin)) 'engines'
                    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
                    $cacheZip=Join-Path $cacheRoot ('cache-'+$newCommit+'.zip')
                    $cacheFiles=@($engineFiles[$primaryPlan.Key])
                    if($primaryPlan.Key -like 'cuda*'){
                        $mjC=$primaryPlan.Key.Substring(4).Split('.')[0]
                        if($cudartFilesByMaj.ContainsKey($mjC)){
                            # v0.3.46: when the cudart runtime is unchanged
                            # (download skipped, digest identical), the
                            # unchanged cudart runtime is NOT re-archived
                            # into this cache - it already exists in bin
                            # and in the older per-commit cache zips, so
                            # only ONE cudart archive is ever kept instead
                            # of streaming ~500 MB into a fresh cache on
                            # every engine update. A lost cudart file is
                            # repaired from the OLDER cache zip (Get-
                            # SgEngineCacheInfo scans all cache-*.zip).
                            if(-not $cudartSkip.ContainsKey($mjC)){ $cacheFiles=@($cacheFiles)+@($cudartFilesByMaj[$mjC]) }
                        }
                    }
                    if(Test-Path -LiteralPath $cacheZip -PathType Leaf){ Remove-Item -LiteralPath $cacheZip -Force }
                    $cacheArchive=[System.IO.Compression.ZipFile]::Open($cacheZip,[System.IO.Compression.ZipArchiveMode]::Create)
                    try {
                        # v0.3.50 (user: 'I would call it a backup'):
                        # the old wording talked about caching, which was
                        # developer jargon - this is a local backup copy
                        # used for repair and offline rollback.
                        $sgCk=0
                        foreach($srcC in $cacheFiles){
                            $sgCk++
                            $status.Text=('Saving the local backup copy (for repair + rollback) '+$sgCk+'/'+$cacheFiles.Count+': '+[System.IO.Path]::GetFileName($srcC)+'...'); [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                            $lvlC=[System.IO.Compression.CompressionLevel]::Optimal
                            if((Get-Item -LiteralPath $srcC).Length -gt 8MB){ $lvlC=[System.IO.Compression.CompressionLevel]::Fastest }
                            $nameC=[System.IO.Path]::GetFileName($srcC)
                            $entryC=$cacheArchive.CreateEntry($nameC,$lvlC)
                            $esC=$entryC.Open()
                            try { $fsC=[System.IO.File]::OpenRead($srcC); try { $fsC.CopyTo($esC) } finally { $fsC.Dispose() } } finally { $esC.Dispose() }
                        }
                        $mfC=$cacheArchive.CreateEntry('manifest.txt',[System.IO.Compression.CompressionLevel]::Optimal)
                        $esM=$mfC.Open()
                        try {
                            $swM=New-Object System.IO.StreamWriter($esM)
                            try {
                                foreach($srcC in $cacheFiles){ $swM.WriteLine(("{0}`t{1}" -f [System.IO.Path]::GetFileName($srcC),(Get-Item -LiteralPath $srcC).Length)) }
                            } finally { $swM.Dispose() }
                        } finally { $esM.Dispose() }
                        # v0.3.46: remember which release this local copy is,
                        # so the updater can list it as a rollback target
                        # even after it fell out of the GitHub release list.
                        $meC=$cacheArchive.CreateEntry('meta.txt',[System.IO.Compression.CompressionLevel]::Optimal)
                        $esE=$meC.Open()
                        try {
                            $swE=New-Object System.IO.StreamWriter($esE)
                            try {
                                $swE.WriteLine(('tag='+[string]$relTag))
                                $swE.WriteLine(('commit='+[string]$newCommit))
                                $swE.WriteLine(('saved='+[datetime]::UtcNow.ToString('yyyy-MM-dd')))
                            } finally { $swE.Dispose() }
                        } finally { $esE.Dispose() }
                    } finally { $cacheArchive.Dispose() }
                    [void]$log.Add(('Local backup copy saved for repair + offline rollback: '+$cacheZip+' ('+$cacheFiles.Count+' files, '+[math]::Round((Get-Item -LiteralPath $cacheZip).Length/1MB)+' MB) - lost engine files can now be repaired locally without any download'))
                    # Keep at most 2 caches: delete the oldest beyond that.
                    $oldCaches=@(Get-ChildItem -LiteralPath $cacheRoot -File -Filter 'cache-*.zip' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $cacheZip } | Sort-Object -Property Name -Descending)
                    for($ci=1; $ci -lt $oldCaches.Count; $ci++){ try { Remove-Item -LiteralPath $oldCaches[$ci].FullName -Force -ErrorAction Stop; [void]$log.Add(('Deleted an old local backup copy beyond the limit of 2 (total): '+$oldCaches[$ci].Name)) } catch {} }
                } catch { [void]$log.Add(('WARNING: the local backup copy could not be saved: '+$_.Exception.Message)) }
            }
            $extraLines=''; $extraOk=0; $extraWarn=0
            foreach($p in @($plan | Where-Object { -not $_.IsPrimary })){
                $exeP=Join-Path $p.Target 'sd-cli.exe'
                if(Test-Path -LiteralPath $exeP -PathType Leaf){
                    $oP=Get-SgEngineVersionOutput $exeP
                    if([string]::IsNullOrWhiteSpace($oP)){
                        $extraWarn++
                        $extraLines+=("`r`nWARNING: the extra "+(& $variantLabelOf $p.Key)+" did not start (no version output) - it stays in "+$p.Target+" but may need a different variant.")
                        [void]$log.Add(('WARNING: extra '+$p.Key+' did not report a version'))
                    } else {
                        $extraOk++
                        $extraLines+=("`r`nExtra "+(& $variantLabelOf $p.Key)+": verified working.")
                        [void]$log.Add(('Extra '+$p.Key+' verified: '+$oP))
                    }
                }
            }
            $modelLines=''; $modelOk=0; $modelFail=0
            foreach($mi in $modelPlan){
                try {
                    $status.Text=('Downloading model '+$mi.Name+' ('+(Format-SgModelSize $mi.RemoteSize)+')...')
                    [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                    [void]$log.Add(('Downloading model '+$mi.RemoteUrl))
                    $mTemp=Join-Path $tempRoot ('model-'+$mi.Name+'.part')
                    $dlSw=[System.Diagnostics.Stopwatch]::StartNew()
                    $statusBase=('Downloading model '+$mi.Name)
                    [void](Save-SgWebFile ([string]$mi.RemoteUrl) $mTemp 7200 {
                        param($bytesR,$totalR,$mbpsR)
                        $etaR=''; if($mbpsR -gt 0.01 -and $totalR -gt 0){ $etaR=' - about '+(Format-SgEta ((($totalR-$bytesR)/1MB)/$mbpsR))+' left' }
                        $status.Text=($statusBase+': '+[math]::Round($bytesR/1MB,1)+' MB'+$(if($totalR -gt 0){' of '+[math]::Round($totalR/1MB,0)+' MB'})+$etaR)
                        [System.Windows.Forms.Application]::DoEvents()
                        return [bool]$script:SgEngineUpdateCancel
                    })
                    $dlSw.Stop()
                    $got=(Get-Item -LiteralPath $mTemp).Length
                    if($got -le 0){ throw ('The model download was empty (0 bytes).') }
                    if($mi.RemoteSize -gt 0 -and $got -ne $mi.RemoteSize){ throw ('download size mismatch (got '+(Format-SgModelSize $got)+', expected '+(Format-SgModelSize $mi.RemoteSize)+')') }
                    # Record the REAL download speed (v0.1.88): the most honest
                    # signal for future 'about X minutes' estimates - blended
                    # with fresh probes when the cache is stale.
                    $dlMBps=0.0
                    if($dlSw.Elapsed.TotalSeconds -gt 1 -and $got -gt 1MB){ $dlMBps=($got/1MB)/$dlSw.Elapsed.TotalSeconds; Save-SgRealDownloadSpeed $dlMBps $got }
                    [void]$log.Add(('Model download ok ('+(Format-SgModelSize $got)+$(if($dlMBps -gt 0){(' at '+[math]::Round($dlMBps,1)+' MB/s')}else{''})+'))'))
                    $destModel=$mi.LocalPath; if(-not $destModel){ $destModel=Join-Path $script:AppRoot ('models\'+$mi.Name) }
                    if(-not (Test-SgModelTargetName $destModel ([string]$mi.Name))){ throw ('Model target mismatch: refusing to rename or overwrite '+[System.IO.Path]::GetFileName($destModel)+' as '+[string]$mi.Name) }
                    if((Test-Path -LiteralPath $destModel -PathType Leaf) -and $modelBackupCheck.Checked){
                        $oldName=Get-SgModelBackupPath $destModel $stamp
                        Rename-Item -LiteralPath $destModel -Destination $oldName -Force
                        [void]$log.Add(('Old model kept as '+(Split-Path -Leaf $oldName)))
                        # Keep at most 3 backups per model: delete the oldest.
                        $oldSiblings=@(Get-ChildItem -LiteralPath ([System.IO.Path]::GetDirectoryName($destModel)) -File -Filter (([System.IO.Path]::GetFileNameWithoutExtension($destModel))+'.old-*') -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)
                        for($bi=3; $bi -lt $oldSiblings.Count; $bi++){
                            try { Remove-Item -LiteralPath $oldSiblings[$bi].FullName -Force -ErrorAction Stop; [void]$log.Add(('Deleted old model backup beyond the limit of 3: '+$oldSiblings[$bi].Name)) } catch { [void]$log.Add(('Could not delete old model backup '+$oldSiblings[$bi].Name+': '+$_.Exception.Message)) }
                        }
                    }
                    $status.Text=('Installing model '+$mi.Name+'...')
                    [System.Windows.Forms.Application]::DoEvents(); & $cancelCheck
                    Copy-Item -LiteralPath $mTemp -Destination $destModel -Force
                    $gotM=(Get-Item -LiteralPath $destModel).Length
                    if($mi.RemoteSize -gt 0 -and $gotM -ne [int64]$mi.RemoteSize){ throw ('installed model file size mismatch for '+$mi.Name+' (got '+(Format-SgModelSize $gotM)+', expected '+(Format-SgModelSize $mi.RemoteSize)+') - likely a full disk; the copy was not accepted') }
                    Remove-Item -LiteralPath $mTemp -Force -ErrorAction SilentlyContinue
                    # v0.3.4: a PRECISION SWITCH installs a file with a NEW name
                    # (e.g. moss_image_sft_bf16 instead of ..._int8_convrot) -
                    # repoint the settings key so the generator loads it.
                    if($mi.Setting){
                        try {
                            $newRel=Get-RelativeAppPath $destModel
                            if([string]$script:Settings[$mi.Setting] -ne $newRel){
                                $script:Settings[$mi.Setting]=$newRel
                                if(Save-Settings){ [void]$log.Add(('Settings updated: '+$mi.Setting+' -> '+$newRel)) }
                            }
                        } catch { [void]$log.Add(('WARNING: could not update settings key '+$mi.Setting+': '+$_.Exception.Message)) }
                    }
                    $modelOk++
                    $modelLines+=("`r`nModel updated: "+$mi.Name+" ("+(Format-SgModelSize $mi.RemoteSize)+")")
                    [void]$log.Add(('Model updated: '+$mi.Name))
                } catch {
                    if($_.Exception.Message -like '*cancelled by user*'){ throw }
                    $modelFail++
                    $modelLines+=("`r`nWARNING: model "+$mi.Name+" could not be updated: "+$_.Exception.Message)
                    [void]$log.Add(('ERROR updating model '+$mi.Name+': '+$_.Exception.Message))
                    try { if($mTemp -and (Test-Path -LiteralPath $mTemp)){ Remove-Item -LiteralPath $mTemp -Force -ErrorAction SilentlyContinue } } catch {}
                }
            }
            $switchHint=''
            if(@($plan | Where-Object { -not $_.IsPrimary }).Count -gt 0){ $switchHint="`r`n`r`nExtra engines are switchable at any time: Hardware / Setup -> pick the matching backend -> Save (the engine switches automatically)." }
            $sameNote=''
            if($newCommit -and $installedCommit -and ($newCommit -eq $installedCommit)){
                $sameNote="`r`nNote: this is the same commit as before - you reinstalled the current version (useful as a repair)."
                [void]$log.Add('Note: the installed commit is unchanged (reinstall)')
            }
            $status.Text=('Done. Engine now: '+$(if($newTag){$newTag}elseif($newCommit){[string]$newCommit}else{$newOut})+'   -   details in logs\engine-update-'+$stamp+'.txt')
            # v0.3.46: the installed build changed - the panel and the list
            # markers must show the new state, not the one from before.
            $installedCommit=$newCommit
            if($newTag){ $installedTag=$newTag }
            $upToDate=($installedCommit -ne '' -and $latestTag -match [regex]::Escape($installedCommit))
            try { $vinv.Text=$(if($installedTag){$installedTag}elseif($installedCommit){[string]$installedCommit}else{'version could not be read'}) } catch {}
            try { $vlav.Text=$(if($upToDate){$latestTag+'   -  UP TO DATE'}else{$latestTag}); if(-not $upToDate){ $vlav.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245) } } catch {}
            try { & $fillReleaseList } catch {}
            [System.Windows.Forms.MessageBox]::Show($g,("The update was completed.`r`n`r`nEngine - previous: {0}, now: {1}{2}{3}{4}{5}`r`n`r`nIf anything behaves strangely, you can restore the previous engine files from the compressed backup:`r`n{6}" -f $(if($prevInstalledTag){$prevInstalledTag}elseif($prevInstalledCommit){[string]$prevInstalledCommit}else{'unknown'}),$(if($newTag){$newTag}elseif($newCommit){[string]$newCommit}else{$newOut}),$sameNote,$extraLines,$modelLines,$switchHint,$backupZip),'Engine & models updated',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        } catch {
            [void]$log.Add(('ERROR: '+$_.Exception.Message))
            $restoredNote='No files needed restoring - the failure happened before anything was replaced.'
            # v0.3.45: move moved-aside extra variant folders back first.
            # v0.3.45 (bugfix): belt-and-braces - skip null entries instead of
            # 'Cannot index into a null array' if anything upstream leaves a
            # null in the list.
            foreach($mv in @($movedExtras)){
                if($null -eq $mv){ continue }
                $newT=[string]$mv[0]; $oldT=[string]$mv[1]
                if(Test-Path -LiteralPath $oldT -PathType Container){
                    if(Test-Path -LiteralPath $newT -PathType Container){ try { Remove-Item -LiteralPath $newT -Recurse -Force -ErrorAction SilentlyContinue } catch {} }
                    try { Move-Item -LiteralPath $oldT -Destination $newT -Force; [void]$log.Add(('Restored previous extra folder: '+$oldT+' -> '+$newT)) } catch { [void]$log.Add(('ERROR restoring extra folder '+$oldT+': '+$_.Exception.Message)) }
                }
            }
            $restoreStage=''
            try {
                $hadBackup=@()
                $restoreStage=''
                if(Test-Path -LiteralPath $backupZip -PathType Leaf){
                    $restoreStage=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Backup-Restore-'+[guid]::NewGuid().ToString('N'))
                    New-Item -ItemType Directory -Path $restoreStage -Force | Out-Null
                    Add-Type -AssemblyName System.IO.Compression.FileSystem
                    [System.IO.Compression.ZipFile]::ExtractToDirectory($backupZip,$restoreStage)
                    $hadBackup=@(Get-ChildItem -LiteralPath $restoreStage -File)
                } elseif(Test-Path -LiteralPath $backupDir){
                    $hadBackup=@(Get-ChildItem -LiteralPath $backupDir -File)
                }
                if($hadBackup.Count -gt 0){
                    $bakNames=@($hadBackup | ForEach-Object { $_.Name })
                    foreach($bak in $hadBackup){ Copy-Item -LiteralPath $bak.FullName -Destination (Join-Path $engineBin $bak.Name) -Force }
                    # v0.3.46 (deferred item b): remove files the FAILED
                    # release installed that the backup does not contain -
                    # otherwise the rollback leaves a mixed old/new engine
                    # (newly downloaded DLLs next to old ones).
                    foreach($inP in @($installedNames)){
                        if($bakNames -contains $inP){ continue }
                        if($preBinNames -contains $inP){ continue }
                        $mixedP=Join-Path $engineBin $inP
                        if(Test-Path -LiteralPath $mixedP){
                            try { Remove-Item -LiteralPath $mixedP -Force -ErrorAction Stop; [void]$log.Add(('Removed file from the failed update (not in backup): '+$inP)) } catch { [void]$log.Add(('WARNING: could not remove file from the failed update: '+$inP+' - '+$_.Exception.Message)) }
                        }
                    }
                    # Verify the previous engine works again after the restore.
                    $bakOut=Get-SgEngineVersionOutput $enginePath
                    if(-not [string]::IsNullOrWhiteSpace($bakOut)){
                        $restoredNote='The previous engine files were restored and verified working again.'
                        [void]$log.Add('Previous engine verified working after restore')
                    } else {
                        $restoredNote='The previous engine files were restored, but sd-cli.exe still does not report a version - copy the files back manually from the backup archive if needed.'
                        [void]$log.Add(('WARNING: the previous engine did not report a version after restore'))
                    }
                }
                # v0.3.46: the CUDA runtime has its own backup - restore it
                # too, so a failed update does not leave a new runtime next
                # to the old engine.
                if($cudartBackupZip -and (Test-Path -LiteralPath $cudartBackupZip -PathType Leaf)){
                    try {
                        $cbrs=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Cudart-Restore-'+[guid]::NewGuid().ToString('N'))
                        New-Item -ItemType Directory -Path $cbrs -Force | Out-Null
                        Add-Type -AssemblyName System.IO.Compression.FileSystem
                        [System.IO.Compression.ZipFile]::ExtractToDirectory($cudartBackupZip,$cbrs)
                        foreach($cf2 in @(Get-ChildItem -LiteralPath $cbrs -File)){
                            Copy-Item -LiteralPath $cf2.FullName -Destination (Join-Path $engineBin $cf2.Name) -Force
                            [void]$log.Add(('Restored the previous CUDA runtime file: '+$cf2.Name))
                        }
                        Remove-Item -LiteralPath $cbrs -Recurse -Force -ErrorAction SilentlyContinue
                    } catch { [void]$log.Add(('WARNING: could not restore the CUDA runtime backup: '+$_.Exception.Message)) }
                }
            } catch { [void]$log.Add(('ERROR during restore: '+$_.Exception.Message)); $restoredNote='The automatic restore attempt failed - the engine may be in a mixed state. Use Restore a backup... in this dialog to restore manually.' }
            try { if($restoreStage -and (Test-Path -LiteralPath $restoreStage)){ Remove-Item -LiteralPath $restoreStage -Recurse -Force -ErrorAction SilentlyContinue } } catch {}
            # v0.3.46: sweep any orphaned staged copies (<name>.sgnew) left by
            # a cancel or failure between the stage copy and the swap.
            try { Get-ChildItem -LiteralPath $engineBin -File -Filter '*.sgnew' -ErrorAction SilentlyContinue | ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; [void]$log.Add(('Removed orphaned staged file: '+$_.Name)) } catch {} } } catch {}
            $status.Text=('Engine update failed: '+$_.Exception.Message)
            [System.Windows.Forms.MessageBox]::Show($g,("The engine update failed: {0}`r`n`r`n{1}`r`n`r`nDetails: logs\engine-update-{2}.txt" -f $_.Exception.Message,$restoredNote,$stamp),'Engine update failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
        } finally {
            $g.Cursor='Default'; $installBtn.Enabled=$true; $pageBtn.Enabled=$true; $closeBtn.Enabled=$true; Set-SgButtonText $closeBtn 'Close'; $script:SgEngineUpdateBusy=$false; $script:SgEngineUpdateCancel=$false; $busyBar.Visible=$false; $ProgressPreference=$oldProgress
            # v0.3.50: sizing is unlocked again only after the install ends
            # (this finally also runs on cancel and failure).
            try { $g.FormBorderStyle='Sizable'; $g.MinimumSize=New-Object System.Drawing.Size(770,748); $g.MaximumSize=New-Object System.Drawing.Size(16384,768) } catch {}
            $restoreBtn.Enabled=$true; $repairBtn.Enabled=($null -ne $script:SgDlgRepair -and [string]$script:SgDlgRepair.Commit -eq [string]$installedCommit); $releaseList.Enabled=$true; $variant.Enabled=$true; $modelBackupCheck.Enabled=$true; $modelsOnlyBtn.Enabled=($script:SgDlgModels.Count -gt 0); $modelsOnlyBtn.Visible=$true; $modelBackupCheck.Visible=($script:SgDlgModels.Count -gt 0); $precCombo.Enabled=$true; $modelsList.Enabled=$true
            foreach($kX in @($script:SgDlgConcrete)){ $cbX=$script:SgDlgExtras[$kX]; if($cbX){ $cbX.Enabled=$true } }
            try { $logDir=Join-Path $script:AppRoot 'logs'; if(-not(Test-Path -LiteralPath $logDir)){New-Item -ItemType Directory -Path $logDir -Force|Out-Null}; ($log -join "`r`n") | Set-Content -LiteralPath (Join-Path $logDir ('engine-update-'+$stamp+'.txt')) -Encoding UTF8 } catch {}
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    })
    # v0.3.50: width reflow for the resizable engine dialog - full-width
    # controls stretch to the client width; the right-hand column (release
    # notes, variant description, Repair/Close buttons) stays glued to the
    # right edge. Height never changes (MaximumSize lock), so the stacked
    # layout cannot overlap.
    $g.Add_Resize({
        try {
            $sgW = $g.ClientSize.Width; if ($sgW -lt 770) { $sgW = 770 }
            foreach ($sgWide in @($sub,$verPanel,$extraLabel,$extraFlow,$modelsLabel,$modelsList,$modelBackupCheck,$status,$busyBar)) {
                try { $sgWide.Width = $sgW - 24 } catch {}
            }
            $notesLabel.Left = $sgW - 12 - $notesLabel.Width
            $notes.Left = $sgW - 12 - $notes.Width
            $variantDesc.Left = $sgW - 12 - $variantDesc.Width
            $closeBtn.Left = $sgW - 12 - $closeBtn.Width
            $repairBtn.Left = $sgW - 12 - $repairBtn.Width
        } catch {}
    })
    Enable-SgKeyToggle $g 0x55  # v0.3.57: Ctrl+U closes too
    [void]$g.ShowDialog($Owner)
    $g.Dispose()
}
function Start-SgCaptureReaders($Process,$Capture) {
    $readerScript = {
        param($stream,$capture,$key)
        try {
            while ($true) {
                $line = $stream.ReadLine()
                if ($null -eq $line) { break }
                $capture[$key] = [string]$capture[$key] + $line + "`n"
            }
        } catch {}
    }
    $runners=@()
    $asyncResults=@()
    try {
        foreach($key in @('Out','Err')) {
            $stream=if($key -eq 'Out'){$Process.StandardOutput}else{$Process.StandardError}
            $runner=[powershell]::Create()
            [void]$runner.AddScript($readerScript).AddArgument($stream).AddArgument($Capture).AddArgument($key)
            $async=$runner.BeginInvoke()
            $runners+=,$runner
            $asyncResults+=,$async
        }
    } catch {
        foreach($runner in $runners) {
            try { $runner.Stop() } catch {}
            try { $runner.Dispose() } catch {}
        }
        throw
    }
    return [pscustomobject]@{ Runners=$runners; Async=$asyncResults }
}

function Show-SgAboutDialog([System.Windows.Forms.Form]$Owner=$null) {
    $d=New-Object System.Windows.Forms.Form
    $d.Text='About Sootglass Studio'
    $d.ClientSize=New-Object System.Drawing.Size(520,252)
    $d.StartPosition='CenterParent'; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false; $d.ShowInTaskbar=$false
    $d.BackColor=[System.Drawing.Color]::FromArgb(25,32,45); $d.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $d.Font=New-Object System.Drawing.Font('Segoe UI',9)
    $title=New-Object System.Windows.Forms.Label; $title.Text='Sootglass Studio'; $title.Location=New-Object System.Drawing.Point(18,14); $title.Size=New-Object System.Drawing.Size(480,30); $title.Font=New-Object System.Drawing.Font('Segoe UI Semibold',15,[System.Drawing.FontStyle]::Bold); $d.Controls.Add($title)
    $description=New-Object System.Windows.Forms.Label; $description.Text='Independent GUI for stable-diffusion.cpp, configured for OpenMOSS MOSS-Image.'; $description.Location=New-Object System.Drawing.Point(18,52); $description.Size=New-Object System.Drawing.Size(480,38); $description.ForeColor=[System.Drawing.Color]::FromArgb(170,184,204); $d.Controls.Add($description)
    $version=New-Object System.Windows.Forms.Label; $version.Text=("Sootglass Studio v{0}  |  Model weights: Apache-2.0" -f $script:AppVersion); $version.Location=New-Object System.Drawing.Point(18,96); $version.Size=New-Object System.Drawing.Size(480,22); $version.ForeColor=[System.Drawing.Color]::FromArgb(170,184,204); $d.Controls.Add($version)
    $website=New-Object System.Windows.Forms.LinkLabel;     $website.Text='OpenMOSS MOSS-Image webpage'; $website.Location=New-Object System.Drawing.Point(18,132); $website.Size=New-Object System.Drawing.Size(450,22); $website.LinkColor=[System.Drawing.Color]::FromArgb(120,180,245); $d.Controls.Add($website)
    $website.Add_LinkClicked({ try { Start-Process -FilePath 'https://openmoss.ai/MOSS-Image/' } catch { [System.Windows.Forms.MessageBox]::Show('The MOSS-Image webpage could not be opened.','About Sootglass Studio')|Out-Null } })
    $github=New-Object System.Windows.Forms.LinkLabel; $github.Text='OpenMOSS/MOSS-Image on GitHub'; $github.Location=New-Object System.Drawing.Point(18,162); $github.Size=New-Object System.Drawing.Size(450,22); $github.LinkColor=[System.Drawing.Color]::FromArgb(120,180,245); $d.Controls.Add($github)
    $github.Add_LinkClicked({ try { Start-Process -FilePath 'https://github.com/OpenMOSS/MOSS-Image' } catch { [System.Windows.Forms.MessageBox]::Show('The MOSS-Image GitHub repository could not be opened.','About Sootglass Studio')|Out-Null } })
    $close=New-Object System.Windows.Forms.Button; $close.Text='Close'; $close.Location=New-Object System.Drawing.Point(414,204); $close.Size=New-Object System.Drawing.Size(88,30); $close.FlatStyle='Flat'; $close.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $close.ForeColor=$d.ForeColor; $d.Controls.Add($close)
    $close.Add_Click({$d.Close()}.GetNewClosure()); $d.AcceptButton=$close; $d.CancelButton=$close
    [void]$d.ShowDialog($Owner)
    $d.Dispose()
}

function Show-GeneratorWindow {
    $defaultOutput=Join-Path $script:AppRoot 'outputs'
    if(-not(Test-Path -LiteralPath $defaultOutput)){New-Item -ItemType Directory -Path $defaultOutput -Force|Out-Null}
    # Migrate the pre-0.1.15 default 'outputs\admin' to the standard 'outputs'.
    # Custom folders chosen by the user are never touched.
    $savedOutput=[string]$script:Settings.OutputPath
    if(-not [string]::IsNullOrWhiteSpace($savedOutput)){
        try {
            $savedFull=[System.IO.Path]::GetFullPath((Get-AbsoluteAppPath $savedOutput))
            $legacyAdmin=[System.IO.Path]::GetFullPath((Join-Path $script:AppRoot 'outputs\admin'))
            if($savedFull.TrimEnd('\','/') -ieq $legacyAdmin.TrimEnd('\','/')){ $script:Settings.OutputPath='outputs' }
        } catch {}
    }
    if([string]::IsNullOrWhiteSpace([string]$script:Settings.OutputPath)){ $script:Settings.OutputPath='outputs' }
    $script:Settings.OutputPath=Get-RelativeAppPath ([string]$script:Settings.OutputPath)
    $defaults = [ordered]@{
        DiffusionModelPath = (Join-Path $script:AppRoot 'models\moss_image_sft_int8_convrot.safetensors')
        LlmPath = (Join-Path $script:AppRoot 'models\Qwen3.5-9B-Q4_K_M.gguf')
        VaePath = (Join-Path $script:AppRoot 'models\flux2-vae.safetensors')
        TokenizerPath = (Join-Path $script:AppRoot 'models\tokenizer_qwen3.5.json')
        OutputPath = $script:Settings.OutputPath
        Steps = 50; CfgScale = 3.0; Width = 1360; Height = 768; ImageCount = 1; Seed = -1
        NegativePrompt = ''; SamplingMethod = 'Default (model)'; Scheduler = 'Default (model)'
        # v0.3.6 engine features (all optional, engine 3b12781+):
        # LivePreview - engine writes step preview PNGs to a temp folder and
        # the Output preview pane shows the newest one while rendering.
        # SageAttention - native CUDA attention speedup. AutoFit lets the
        # engine keep components on the GPU when they fit and move only the
        # components that do not. CacheMode - 'EasyCache' skips redundant
        # DiT compute between steps.
        LivePreview = '1'; SageAttention = '0'; AutoFit = '1'; CacheMode = 'Off'
        # v0.3.46: window texture - a created image as a dimmed background
        # for the main window (header + the two cards). '' = no texture.
        WindowTexturePath = ''; WindowTextureDim = 'Medium'
        # v0.3.7 Advanced tuning (all optional; blank/off = flag omitted):
        # Guidance = distilled guidance scale (engine default 3.5).
        # Circular = tileable output padding. SamplerRng = sampler RNG mode.
        # MaxVram = per-device VRAM budget in GiB. EagerLoad / DisablePrefetch
        # = loading behaviour experiments.
        Guidance = ''; Circular = 'off'; SamplerRng = ''; MaxVram = ''; EagerLoad = '0'; DisablePrefetch = '0'
        # v0.3.8 LoRA support (engine 3b12781): LoRAs are selected by PROMPT
        # tags <lora:file_stem:multiplier> resolved against --lora-model-dir;
        # there are no per-LoRA CLI flags. LoraSelection stores checked stems
        # and their strengths ('stem:0.8|stem2:1.0', pipe-separated).
        # LoraApplyMode is persisted but not exposed (engine default 'auto').
        LoraDir = 'models\loras'; LoraSelection = ''; LoraApplyMode = 'auto'
        # v0.3.9 preview choices (Generation dialog): which decoder the engine
        # uses for step previews and how often a preview is written.
        # vae default (user: proj preview was unreadable until the last steps;
        # vae decodes with the real VAE so the preview looks like the result).
        PreviewMethod = 'vae'; PreviewInterval = '4'
    }
    foreach ($key in $defaults.Keys) { if (-not $script:Settings.Contains($key) -or [string]::IsNullOrWhiteSpace([string]$script:Settings[$key])) { $script:Settings[$key] = $defaults[$key] } }
    # Resolve saved model paths against the portable app folder. If an old
    # absolute path no longer exists, reuse the matching file in this app's models folder.
    foreach ($key in @('DiffusionModelPath','LlmPath','VaePath','TokenizerPath')) {
        $savedPath = Get-AbsoluteAppPath ([string]$script:Settings[$key])
        if (-not (Test-Path -LiteralPath $savedPath -PathType Leaf)) {
            $portablePath = Join-Path (Join-Path $script:AppRoot 'models') ([System.IO.Path]::GetFileName([string]$script:Settings[$key]))
            if (Test-Path -LiteralPath $portablePath -PathType Leaf) { $script:Settings[$key] = Get-RelativeAppPath $portablePath }
        }
    }
    $history = @()
    if ($script:HistoryEnabled -and -not $script:HistoryLocked -and $script:Settings.PromptHistory) { $history = @($script:Settings.PromptHistory) }
    $script:GeneratedFiles = New-Object System.Collections.ArrayList
    $script:SelectedFile = $null
    # One-off queued runs (currently only the quick benchmark uses this).
    $script:BenchQueue = New-Object System.Collections.ArrayList
    $script:BenchTotal = 0
    $script:BenchStartedAt = $null

    function Get-SgShortName([string]$Text,[int]$MaxChars) {
        # Shortens long device/model names for one-line UI labels: keeps the
        # start of the string and marks the cut with an ellipsis, so a label
        # never pushes neighbouring text off-screen on small displays.
        $t = [string]$Text
        if ([string]::IsNullOrWhiteSpace($t)) { return $t }
        if ($t.Length -le $MaxChars) { return $t }
        return ($t.Substring(0, [Math]::Max(1, $MaxChars - 1)).TrimEnd() + [char]0x2026)
    }

    $f = New-Object System.Windows.Forms.Form
    # v0.2.4: the layout is suspended while the controls are built. Every
    # Controls.Add used to trigger a full layout pass of the (already
    # visible) window - one pass at the end is ~45 ms faster.
    try { $f.SuspendLayout() } catch {}
    # Compact window (v0.1.96-98): 1052 x 551 - the app-level entries
    # (output folder, model files, benchmarks, error report) moved into the
    # header Options menu, so the left panel holds only generation controls
    # and got much shorter. The action row follows the controls on taller resizes.
    $f.Text = "Sootglass Studio v$($script:AppVersion) | stable-diffusion.cpp GUI"; $f.ClientSize=New-Object System.Drawing.Size(1000,500); $f.MinimumSize=New-Object System.Drawing.Size(880,539); $f.StartPosition='CenterScreen'
    # v0.3.57: keyboard shortcuts. KeyPreview lets the form see the keys
    # BEFORE the focused child (a text box) eats them - without it, Ctrl+Enter
    # in the prompt box would only insert a line break.
    $f.KeyPreview=$true
    # Restore position and size before the first show so the window opens
    # directly at its saved bounds instead of visibly resizing after startup.
    # Update-SgWorkspaceLayout sizes the panels once all controls exist.
    try { Restore-SgWindowBounds $f } catch {}
    # v0.3.49 (audit): SgScreenFit is defined further down in this function,
    # so this call did NOTHING (the script block did not exist yet and the
    # error was swallowed). The real startup call sits right after the
    # definition; the resize handler must never call it again.
    # v0.3.46 (fix, user: 'maximise from a small window, press restore and
    # it comes back ALMOST FULL SCREEN instead of the small window'):
    # the screen-fit code ran on every Resize. A maximized window is always
    # bigger than the working area, so the fit code called
    # $f.Size = (working area - 16). Setting Size on a MAXIMIZED window
    # silently REPLACES the restore bounds, so the next restore used that
    # almost-full-screen size - and the saved window bounds (save-on-close)
    # inherited it too.
    # Fix: the fit code never touches a maximized/minimized window, so Windows
    # keeps the real restore bounds.
    # v0.3.47 (live user: "unable to adjust window size now"): v0.3.46 also
    # re-applied the remembered bounds on EVERY normal Resize. After one
    # maximize/restore the window snapped back to that size and its border
    # could not be dragged. Windows restores the pre-maximize bounds on its
    # own once SgScreenFit leaves maximized windows alone, so the Resize
    # handler must never force a size.
    # v0.3.49 (audit): the resize path must NOT set the window size and must
    # NOT move it. Doing that while the user drags a border fights the mouse:
    # the window jumps, the drag snaps back, and the restore bounds are lost
    # (the 'restore comes back almost full screen' bug). The screen fit runs
    # ONCE at startup (below) and the window is capped to the work area with
    # MaximumSize, so nothing has to be clamped while the user drags.
    # v0.2.3: the window is shown EARLY (frame + header + the two card
    # panels) and the controls are added while the user already looks at it.
    # The old code built every control first and only then showed the
    # window, so Sootglass stayed invisible for ~0.8 s. The screen-fit code that
    # used to run in the Shown event now runs explicitly after the build
    # (see below) - the Shown event fires far too early for it.
    # v0.2.3: this lives in a SCRIPT variable, not on the Form: assigning an
    # unknown property to a .NET object ('$f.ScreenFit = {...}') throws in
    # PowerShell (the same trap as ComboBox.FlatAppearance).
    $script:SgScreenFit={
        $sc=[System.Windows.Forms.Screen]::FromControl($f)
        $wa = $sc.WorkingArea
        $mw = [Math]::Min(880, $wa.Width - 16)
        $mh = [Math]::Min(539, $wa.Height - 16)
        $f.MinimumSize = New-Object System.Drawing.Size([Math]::Max(600,$mw), [Math]::Max(500,$mh))
        # v0.3.46 (fix): a maximized/minimized window must never be resized
        # here - setting Size while maximized destroys the restore bounds
        # (the 'restore comes back almost full screen' bug). Screen-fit
        # only applies to a NORMAL window.
        if ($f.WindowState -ne [System.Windows.Forms.FormWindowState]::Normal) { return }
        $nw = [Math]::Min($f.Width, $wa.Width - 16)
        $nh = [Math]::Min($f.Height, $wa.Height - 16)
        if ($nw -ne $f.Width -or $nh -ne $f.Height) {
            $f.Size = New-Object System.Drawing.Size($nw, $nh)
            $f.Location = New-Object System.Drawing.Point(($wa.Left+[int](($wa.Width - $nw) / 2)), ($wa.Top+[int](($wa.Height - $nh) / 2)))
        }
    }
    # v0.3.49 (audit): fit the window into the work area ONCE, at startup.
    # The resize handler never sets Size/Location again - that is what made
    # the window jump while it was dragged and what destroyed the restore
    # bounds after a maximize/restore.
    try { & $script:SgScreenFit } catch {}
    # Cap the window to the work area so it cannot be dragged bigger than the
    # screen: then no clamping is ever needed in the middle of a drag.
    try {
        $wa2 = [System.Windows.Forms.Screen]::FromControl($f).WorkingArea
        $f.MaximumSize = New-Object System.Drawing.Size($wa2.Width, $wa2.Height)
    } catch {}
    # v0.3.13: the page background used to be a distinct darker tone
    # (18,22,31), which read as stray 'stripes' at the sides and bottom
    # wherever the card panels left a margin. The main window background is
    # now the same tone as the cards (27,34,47) so the margins blend away,
    # and the cards carry a subtle 1 px border so they still read as panels.
    $f.BackColor=[System.Drawing.Color]::FromArgb(27,34,47); $f.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $f.Font=New-Object System.Drawing.Font('Segoe UI',9)
    # Keep the form hidden while its controls are created and positioned.
    # Application.Run shows it only after the saved-size layout is ready.
    try { $f.Refresh() } catch {}
    $cPanel=[System.Drawing.Color]::FromArgb(25,32,45); $cCard=[System.Drawing.Color]::FromArgb(27,34,47); $cText=[System.Drawing.Color]::FromArgb(230,236,245); $cMuted=[System.Drawing.Color]::FromArgb(145,161,185); $cAccent=[System.Drawing.Color]::FromArgb(45,112,173)

    # Compact header (v0.1.96): 68 -> 50 px, title 17 pt -> 13 pt, buttons
    # 30 px -> 24 px tall. Same responsive placement logic as before.
    $head=New-Object System.Windows.Forms.Panel; $head.Dock='Top'; $head.Height=50; $head.BackColor=$cPanel; $f.Controls.Add($head)
    $ttl=New-Object System.Windows.Forms.Label; $ttl.Text="Sootglass  /  IMAGE STUDIO  v$($script:AppVersion)"; $ttl.Font=New-Object System.Drawing.Font('Segoe UI Semibold',13,[System.Drawing.FontStyle]::Bold); $ttl.AutoSize=$true; $ttl.Location=New-Object System.Drawing.Point(20,5); $head.Controls.Add($ttl)
    $gpuSubtitle='GPU: automatic'
    if($script:Settings.Contains('PreferredGpuIndex') -and [int]$script:Settings.PreferredGpuIndex -ge 0){
        $gpuSubtitle="GPU: $(Get-SgShortName ([string]$script:Settings.PreferredGpuName) 34)"
        if([string]::IsNullOrWhiteSpace([string]$script:Settings.PreferredGpuName)){ $gpuSubtitle="GPU: device $($script:Settings.PreferredGpuIndex)" }
    } else {
        # Automatic still SHOWS which GPU will be used (user: 'it should
        # instead show what gpu was chosen'). The engine picks the best
        # available device at start; the detected discrete adapter is what it
        # will be in practice.
        # v0.2.3: the adapter scan takes ~155 ms, so it no longer runs BEFORE
        # the window is shown. The header starts with 'GPU: detecting...' and
        # the label is filled in as soon as the window is up (see the Shown
        # handler below).
        # v0.2.4: the CACHED card name is shown instantly (no 'GPU:
        # detecting...' wait). The live scan runs on a background runspace and
        # refreshes the label when it lands.
        # v0.3.50: automatic is now resolved BY Sootglass (fastest NVIDIA card
        # by VRAM, pinned by UUID) - show exactly that card, not a guess.
        $autoGpu = Get-SgFastestCuda
        if ($autoGpu) { $gpuSubtitle = "GPU: automatic ($((Get-SgShortName $autoGpu.Name 34)))" }
        else {
            $cachedGpu = Get-SgCachedGpuName
            if ($cachedGpu) { $gpuSubtitle = "GPU: automatic ($(Get-SgShortName $cachedGpu 34))" } else { $gpuSubtitle = 'GPU: automatic (detecting...)' }
        }
    }
    $subt=New-Object System.Windows.Forms.Label; $subt.Text="LOCAL IMAGE GENERATION  -  $gpuSubtitle"; $subt.ForeColor=$cMuted; $subt.AutoSize=$true; $head.Controls.Add($subt)
    # DPI-SAFE HEADER STACK (artifact fix): the old fixed offsets (title y=5,
    # subtitle y=29 in a 50 px header) overlapped at 150% DPI - the title
    # label's bottom edge cut a horizontal line through the subtitle's glyphs
    # (visible as a strike through 'TION'). The subtitle now sits BELOW the
    # title's actual rendered height and the header grows to fit, so it is
    # correct at any DPI.
    $ttl.Location=New-Object System.Drawing.Point(20,4)
    $subt.Location=New-Object System.Drawing.Point(23, ($ttl.Bottom + 2))
    $neededHead = $subt.Bottom + 6
    if ($head.Height -lt $neededHead) { $head.Height = $neededHead }
    # v0.2.3: the GPU name is filled in AFTER the window is visible (the scan
    # costs ~155 ms and must not delay the first paint).
    # v0.2.3: the truncation is inlined on purpose. Get-SgShortName is a
    # NESTED function of this one, and GetNewClosure captures variables but
    # NOT nested function definitions - calling it from the closure ended in
    # 'Get-SgShortName is not recognized' and the header stayed on
    # 'GPU: detecting...' forever.
    # v0.2.4: the header is filled from the BACKGROUND scan - the UI thread
    # is never blocked by the ~120 ms CIM query. If the background scan
    # failed, the slow synchronous path is used as a fallback.
    # v0.2.4: the header is filled from the BACKGROUND scan - the UI thread
    # is never blocked by the ~120 ms CIM query. If the background scan
    # failed, the slow synchronous path is used as a fallback.
    # NOTE: inside a GetNewClosure '$script:' may point at the closure's own
    # module scope, so every write to the app state goes through a top-level
    # function (Set-SgInventory / Set-SgGpuScanDone) instead.
    # v0.3.50: this refresh used to stamp the FIRST physical card, clobbering
    # the 'automatic (...)' subtitle. Automatic is Sootglass's own choice now
    # (fastest NVIDIA by VRAM, pinned by UUID) - show that card and keep the
    # 'automatic' word, so the header always says what a run will actually use.
    # v0.3.50 CLOSURE RULES (error-20261130_192908): inside GetNewClosure
    # $script: may point at the closure's own module scope, so reading
    # $script:Settings there threw 'method on a null-valued expression' - and
    # nested functions (Get-SgShortName) are invisible to closures. Both are
    # resolved OUTSIDE the closure and passed in as captured locals.
    $sgAutoGpuExplicit = $script:Settings.Contains('PreferredGpuIndex') -and [int]$script:Settings.PreferredGpuIndex -ge 0
    $script:RefreshGpuSubtitle={ $items=Get-SgGpuScanResult; if($null -eq $items){ return }; $all=@($items); if($all.Count -eq 0){ $all=@(Get-GpuInventory) }; Set-SgInventory $all; Set-SgGpuScanDone; $autoExplicit = $sgAutoGpuExplicit; if(-not $autoExplicit){ $autoGpu=Get-SgFastestCuda; if($autoGpu){ $an=[string]$autoGpu.Name; if($an.Length -gt 34){ $an=$an.Substring(0,33).TrimEnd()+[char]0x2026 }; $subt.Text="LOCAL IMAGE GENERATION  -  GPU: automatic ($an)"; Save-SgCachedGpuName $autoGpu.Name; return } }; $tryGpus=@($all | Where-Object { -not $_.IsVirtual -and $_.Vendor -ne 'Unknown' }); if($tryGpus.Count -gt 0){ $gname=[string]$tryGpus[0].Name; if($gname.Length -gt 34){ $gname=$gname.Substring(0,33).TrimEnd()+[char]0x2026 }; $subt.Text="LOCAL IMAGE GENERATION  -  GPU: $gname"; Save-SgCachedGpuName $gname } else { $subt.Text="LOCAL IMAGE GENERATION  -  GPU: not detected" } }.GetNewClosure()
    $backendText=[string]$script:Settings.Backend; if (-not $script:Settings.BackendSelectionSaved) { $backendText='Not configured' }
    $backendBadge=New-Object System.Windows.Forms.Label; $backendBadge.Text="BACKEND  $backendText"; $backendBadge.AutoSize=$true; $backendBadge.ForeColor=[System.Drawing.Color]::FromArgb(125,205,164); $backendBadge.Location=New-Object System.Drawing.Point(535,17); $head.Controls.Add($backendBadge)
    # Header OPTIONS MENU (v0.1.97, user: 'these are really options'): the
    # three former header buttons (Hardware / Setup, Update engine, Update
    # Sootglass) fold into ONE 'Options' dropdown button - the header stays
    # uncluttered and narrower windows keep room for the BACKEND badge.
    # Header OPTIONS MENU (v0.1.97/98): app-level entries live here instead
    # of cluttering the main window - Output folder..., Model files...,
    # Benchmarks..., Error report plus Hardware / Setup and the updaters.
    # Item labels show live status (folder name, model-file health) on open.
    # v0.3.46: menu tooltips stay visible 20s (5s is not enough to read).
    # Walks every nested ToolStripDropDown and bumps the internal ToolTip.
    function Set-SgMenuTipDelay([System.Windows.Forms.ToolStrip]$menu){
        try {
            $flags=[System.Reflection.BindingFlags]'NonPublic,Instance'
            $prop=[System.Windows.Forms.ToolStrip].GetProperty('ToolTip',$flags)
            $seen=New-Object 'System.Collections.Generic.HashSet[object]'
            $stack=New-Object 'System.Collections.Generic.Stack[object]'
            $stack.Push($menu)
            while($stack.Count -gt 0){
                $cur=$stack.Pop()
                if(-not $seen.Add($cur)){ continue }
                if($prop){
                    $tt=$prop.GetValue($cur,$null)
                    if($tt){ $tt.AutoPopDelay=300000; $tt.InitialDelay=300; $tt.ReshowDelay=100 }
                }
                foreach($it in $cur.Items){
                    if($it -is [System.Windows.Forms.ToolStripMenuItem] -and $it.DropDownItems.Count -gt 0){
                        foreach($sub in $it.DropDownItems){
                            if($sub -is [System.Windows.Forms.ToolStrip]){ $stack.Push($sub) }
                        }
                    }
                }
            }
        } catch {}
    }
    $sgOptionsMenu=New-Object System.Windows.Forms.ContextMenuStrip
    $sgOptionsMenu.ShowItemToolTips=$true
    # v0.3.57: shortcuts are PRINTED on the right of each row via the item-level
    # ShortcutKeyDisplayString below. NOTE: ContextMenuStrip has NO ShowShortcutKeys
    # property (that belongs to ToolStripDropDownMenu) - setting it here killed the
    # whole app at startup (error logs 2026-12-03_1538/1539).
    # v0.3.46 (user: '5 sec tooltip is not enough to read'): ToolStrip menu
    # tooltips run on an internal ToolTip with the 5s default. Extend it to
    # 20s for the Options menu and every nested submenu via reflection.
    # Same for the gallery right-click menu (added where it is built).
    Set-SgMenuTipDelay $sgOptionsMenu
    # v0.3.57 (user): the Options menu was too flat/unordered. Grouped as:
    # engine content -> output quality -> tools -> app/updates -> About last.
    # Every shortcut key is unchanged; only ordering/grouping was rebuilt.
    $miModels=$sgOptionsMenu.Items.Add('&Model files...')
    $miModels.ShortcutKeyDisplayString='Ctrl+M'
    $miModels.ToolTipText='Shows and changes the engine and model file paths, and reports whether all five files are found.'
    $miModels.Add_Click({ Show-SgModelFilesDialog })
    $miLora=$sgOptionsMenu.Items.Add('L&oRA models...')
    $miLora.ShortcutKeyDisplayString='Ctrl+L'
    $miLora.ToolTipText='Optional LoRA add-ons: see what is published for Sootglass'+"`r`n"+'and download the ones you want. Nothing is fetched without your OK.'
    $miLora.Add_Click({ Show-SgLoraDownloadDialog $f })
    [void]$sgOptionsMenu.Items.Add('-')
    $miSwitch=$sgOptionsMenu.Items.Add('Switch mode&ls...')
    $miSwitch.ShortcutKeyDisplayString='Ctrl+K'
    $miSwitch.Add_Click({ Show-SgSwitchModels $f })
    $miSwitch.ToolTipText='Switch installed model precisions instantly (Quantized / Q8 / BF16).'+"`r`n"+'Shares VAE, tokenizer and engine; only diffusion model and LLM differ.'
    $miEngine=$sgOptionsMenu.Items.Add('&Update engine...')
    $miEngine.ShortcutKeyDisplayString='Ctrl+U'
    $miEngine.Add_Click({ Show-SgEngineUpdateDialog $f })
    $miEngine.ToolTipText='Updates the sd-cli engine core files (the renderer in bin):'+"`r`n"+'changelogs and the newest build. Sootglass itself is not changed.'
        [void]$sgOptionsMenu.Items.Add('-')
    $miTex=$sgOptionsMenu.Items.Add('Window &texture...')
    $miTex.ShortcutKeyDisplayString='Ctrl+T'
    # v0.3.46 (user: 'im happy, then arrrghhh'): the keep-face restore is a
    # choice, not a forced last step.
    # v0.3.50 (user: 'requires user to keep clicking that line to change'):
    # the click-to-cycle item was replaced by a submenu with checkmarks -
    # one click picks the mode directly and the open menu shows what is
    # active, instead of cycling Full -> Soft -> Off blind.
    $miKeep=$sgOptionsMenu.Items.Add('&Keep-face restore')
    $miKeep.ToolTipText='Masked inpaint: how much of the ORIGINAL survives in the kept region.'+"`r`n"+'Full = pixel-exact face. Soft = 85% original + engine grain.'+"`r`n"+'Off = raw engine output.'
    $sgKeepModes=@('Full','Soft','Off')
    $sgKeepItems=@{}
    foreach($km in $sgKeepModes){
        $kmi=$miKeep.DropDownItems.Add($(switch($km){ 'Full'{'Full - pixel-exact face'} 'Soft'{'Soft - 85% original + engine grain'} default{'Off - raw engine output'} }))
        $kmi.CheckOnClick=$false
        $sgKeepItems[$km]=$kmi
        $kmi.Add_Click({
            $script:Settings.KeepRestore=$km
            try { [void](Save-Settings) } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
    "+$_.Exception.Message)) } catch {} }
            foreach($km2 in $sgKeepModes){ $sgKeepItems[$km2].Checked=($km2 -eq $km) }
            $status.Text=('Keep-face restore: '+$km+' - applies to masked inpaint completions')
        })
    }
    # checkmarks are refreshed every time the submenu opens, so an external
    # change (settings reset) can never leave a stale checkmark behind.
    # anything not Soft/Off (missing after a settings reset) means Full.
    $miKeep.Add_DropDownOpening({
        $effKeep=[string]$script:Settings.KeepRestore
        if($effKeep -ne 'Soft' -and $effKeep -ne 'Off'){ $effKeep='Full' }
        foreach($km2 in $sgKeepModes){ $sgKeepItems[$km2].Checked=($km2 -eq $effKeep) }
    })
    $effKeep=[string]$script:Settings.KeepRestore
    if($effKeep -ne 'Soft' -and $effKeep -ne 'Off'){ $effKeep='Full' }
    foreach($km2 in $sgKeepModes){ $sgKeepItems[$km2].Checked=($km2 -eq $effKeep) }
    $miTex.ToolTipText='Use one of your created images as a dimmed background texture'+"`r`n"+'for the main window. A private copy of the image is kept'+"`r`n"+'inside the app (config'+[char]92+'window-texture.png), so deleting'+"`r`n"+'or moving the original does not remove the texture.'
    $miTex.Add_Click({
        $d=New-Object System.Windows.Forms.Form
        $d.Text='Window texture'; $d.ClientSize=New-Object System.Drawing.Size(470,168)
        $d.Font=New-Object System.Drawing.Font('Segoe UI',9); $d.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $d.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245)
        $d.StartPosition='CenterParent'; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false
        $texInfo=New-Object System.Windows.Forms.Label; $texInfo.Text='Pick a created image (for example one from the output folder) as the window background. A dark veil keeps every control readable. Solid flat colors also work well.'; $texInfo.Location=New-Object System.Drawing.Point(12,10); $texInfo.Size=New-Object System.Drawing.Size(446,44); $d.Controls.Add($texInfo)
        $texPick=New-Object System.Windows.Forms.Button; $texPick.Text='Pick image...'; $texPick.Location=New-Object System.Drawing.Point(12,62); $texPick.Size=New-Object System.Drawing.Size(110,28); $texPick.FlatStyle='Flat'; $texPick.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $d.Controls.Add($texPick)
        $texPathBox=New-Object System.Windows.Forms.TextBox; $texPathBox.Location=New-Object System.Drawing.Point(130,66); $texPathBox.Size=New-Object System.Drawing.Size(326,23); $texPathBox.ReadOnly=$true; $texPathBox.Text=[string]$script:Settings.WindowTexturePath; $d.Controls.Add($texPathBox)
        $texDimLbl=New-Object System.Windows.Forms.Label; $texDimLbl.Text='Veil'; $texDimLbl.Location=New-Object System.Drawing.Point(12,100); $texDimLbl.AutoSize=$true; $d.Controls.Add($texDimLbl)
        $texDim=New-Object System.Windows.Forms.ComboBox; $texDim.DropDownStyle='DropDownList'; $texDim.Location=New-Object System.Drawing.Point(52,97); $texDim.Size=New-Object System.Drawing.Size(110,23)
        foreach($tdi in @('Light','Medium','Strong')){[void]$texDim.Items.Add($tdi)}
        if(@('Light','Medium','Strong') -contains [string]$script:Settings.WindowTextureDim){ $texDim.SelectedItem=[string]$script:Settings.WindowTextureDim } else { $texDim.SelectedItem='Medium' }
        $d.Controls.Add($texDim)
        $texApply=New-Object System.Windows.Forms.Button; $texApply.Text='Apply & save'; $texApply.Location=New-Object System.Drawing.Point(238,97); $texApply.Size=New-Object System.Drawing.Size(104,28); $texApply.FlatStyle='Flat'; $texApply.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $texApply.ForeColor=[System.Drawing.Color]::White; $d.Controls.Add($texApply)
        $texClear=New-Object System.Windows.Forms.Button; $texClear.Text='Clear'; $texClear.Location=New-Object System.Drawing.Point(350,97)
        # v0.3.46 tooltip audit: texture controls.
        $ttip=New-Object System.Windows.Forms.ToolTip; $ttip.AutoPopDelay=300000; $ttip.InitialDelay=300; Add-SgTipDispose $ttip $texPick
        $ttip.SetToolTip($texPick,'Choose an image file to use as the app background texture.')
        $ttip.SetToolTip($texPathBox,'Path of the texture image.')
        $ttip.SetToolTip($texDim,'How strongly the texture is veiled (darkened) under the UI.')
        $ttip.SetToolTip($texApply,'Use this texture and save it for future sessions.')
        $ttip.SetToolTip($texClear,'Remove the texture and return to the plain dark background.'); $texClear.Size=New-Object System.Drawing.Size(88,28); $texClear.FlatStyle='Flat'; $texClear.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $d.Controls.Add($texClear)
        $texPick.Add_Click({
            $ofd=New-Object System.Windows.Forms.OpenFileDialog
            $ofd.Title='Pick the window texture image'; $ofd.Filter='Images (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp|All files (*.*)|*.*'
            try { $outDirTex=Get-AbsoluteAppPath ([string]$script:Settings.OutputPath); if(Test-Path -LiteralPath $outDirTex -PathType Container){ $ofd.InitialDirectory=$outDirTex } } catch {}
            if($ofd.ShowDialog($d) -eq [System.Windows.Forms.DialogResult]::OK){ $texPathBox.Text=$ofd.FileName }
            $ofd.Dispose()
        })
        $texApply.Add_Click({
            if([string]::IsNullOrWhiteSpace($texPathBox.Text)){ $texClear.PerformClick(); return }
            # v0.3.54 (user: 'when I delete the file I picked as the texture the image is
            # cached, but after closing SG the texture is gone'): the chosen image is
            # copied INTO the app once (config\window-texture.png) and the setting
            # stores the copy's path - deleting or moving the original no longer wipes
            # the texture between sessions.
            $texCache=[System.IO.Path]::Combine($script:AppRoot,'config')
            try { New-Item -ItemType Directory -Path $texCache -Force | Out-Null } catch {}
            $texCached=[System.IO.Path]::Combine($texCache,'window-texture.png')
            try {
                $srcTex=$texPathBox.Text.Trim()
                if([System.IO.Path]::GetExtension($srcTex).ToLowerInvariant() -eq '.png'){ Copy-Item -LiteralPath $srcTex -Destination $texCached -Force }
                else { $tImg=[System.Drawing.Image]::FromFile($srcTex); try { $tImg.Save($texCached,[System.Drawing.Imaging.ImageFormat]::Png) } finally { $tImg.Dispose() } }
                $script:Settings.WindowTexturePath=Get-RelativeAppPath $texCached
            } catch {
                # copy failed (locked/read-only): fall back to referencing the original
                $script:Settings.WindowTexturePath=Get-RelativeAppPath $srcTex
            }

            $script:Settings.WindowTextureDim=[string]$texDim.SelectedItem
            try { [void](Save-Settings) } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
    "+$_.Exception.Message)) } catch {} }
            Set-SgWindowTexture
            $d.Close()
        })
        $texClear.Add_Click({
            $script:Settings.WindowTexturePath=''; $script:Settings.WindowTextureDim='Medium'
            try { Remove-Item -LiteralPath $texCached -Force -ErrorAction SilentlyContinue } catch {}
            try { [void](Save-Settings) } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
    "+$_.Exception.Message)) } catch {} }
            Set-SgWindowTexture
            $d.Close()
        })
    Enable-SgKeyToggle $d 0x41  # v0.3.57: same key closes the window
        $d.ShowDialog($f) | Out-Null
        $d.Dispose()
    })
    $miPower=$sgOptionsMenu.Items.Add('Power &saver')
    $miPower.ToolTipText='Slows rendering down on purpose so the PC keeps its speed (CPU and'+"`r`n"+'GPU) for other programs while images render in the background.'
    $psLevels=@(@('Off','Off (full speed)'),@('Gentle','Gentle (other programs first)'),@('Max saving','Max saving (PC fully responsive)'))
    foreach($psL in $psLevels){
        $psItem=$miPower.DropDownItems.Add([string]$psL[1])
        $psItem.ToolTipText=switch([string]$psL[0]){
            'Gentle' { 'The engine runs at below-normal priority: other programs get the CPU and GPU first. Generation is somewhat slower.' }
            'Max saving' { 'The engine runs at lowest priority: the PC stays fully responsive. Generation can take much longer.' }
            default { 'Full speed - no throttling (the default).' }
        }
        $psLvl=[string]$psL[0]
        $psItem.Add_Click({ Set-SgPowerSaver $psLvl }.GetNewClosure())
    }
    $psMenuRef=$miPower
        [void]$sgOptionsMenu.Items.Add('-')
    $miBench=$sgOptionsMenu.Items.Add('&Benchmarks...')
    $miBench.ShortcutKeyDisplayString='Ctrl+B'
    $miBench.ToolTipText='Measured render times per size/steps, and time estimates'+"`r`n"+'for your settings and bigger jobs. Plus the quick benchmark.'
    $miBench.Add_Click({ Show-SgBenchmarkDialog })
    $miReport=$sgOptionsMenu.Items.Add('&Log && report...')
    $miReport.ShortcutKeyDisplayString='Ctrl+E'
    $miReport.ToolTipText='Generation logs (run-*.txt) + the anonymised error report in ONE window.'+"`r`n"+'The report button copies/saves as before; nothing is sent online.'
    $miReport.Add_Click({ Show-SgLogReportDialog })
    [void]$sgOptionsMenu.Items.Add('-')
    $miShortcuts=$sgOptionsMenu.Items.Add('&Keyboard shortcuts...')
    $miShortcuts.ShortcutKeyDisplayString='Ctrl+/'
    $miShortcuts.ToolTipText='Every keyboard shortcut in one list.'
    $miShortcuts.Add_Click({ Show-SgShortcutDialog })
    [void]$sgOptionsMenu.Items.Add('-')
    $miHistoryCode=$sgOptionsMenu.Items.Add('&Prompt history code...')
    $miHistoryCode.ShortcutKeyDisplayString='Ctrl+Shift+P'
    $miHistoryCode.AccessibleName='Manage encrypted prompt history code'
    $miHistoryCode.ToolTipText='Opens the prompt history menu (same as the History button on the left panel):'+"`r`n"+'unlock, change or reset the code, or turn history on or off - whatever fits the current state.'
    $miHistoryCode.Add_Click({ Show-SgHistoryCodeMenu $f })
    # v0.3.57 (user): 'Output folder...' removed from this menu - the main window
    # already has an 'Open output' button and the folder is exported in Setup.
    $miSetup=$sgOptionsMenu.Items.Add('Hardware / Se&tup...')
    $miSetup.ShortcutKeyDisplayString='Ctrl+H'
    $miSetup.Add_Click({ $f.Tag='SETUP'; $f.Close() })
    $miSetup.ToolTipText='Adapter detection, backend selection (CUDA / Vulkan / ROCm / SYCL / CPU) and GPU preference.'
    $miUpdate=$sgOptionsMenu.Items.Add('Update &Sootglass...')
    $miUpdate.ShortcutKeyDisplayString='Ctrl+Shift+U'
    $miUpdate.ToolTipText='Updates the Sootglass application itself (the program files).'+"`r`n"+'Models, outputs and the engine are not touched.'
    [void]$sgOptionsMenu.Items.Add('-')
    $miReset=$sgOptionsMenu.Items.Add('Reset &all settings to defaults...')
    $miReset.ToolTipText='Clear saved preferences and use defaults on the next launch.'+"`r`n"+'Models, outputs and encrypted prompt history are preserved.'
    $miReset.Add_Click({ [void](Reset-SgSettings $f) })
    $miAbout=$sgOptionsMenu.Items.Add('&About Sootglass Studio...')
    $miAbout.ShortcutKeyDisplayString='Ctrl+Shift+A'
    $miAbout.ToolTipText='About this GUI for stable-diffusion.cpp, with links to the OpenMOSS MOSS-Image project.'
    $miAbout.Add_Click({ Show-SgAboutDialog $f })
        [void]$sgOptionsMenu.Items.Add('-')
    $sgOptionsMenu.Add_Opening({
        try {
            $missing = 0
            try { $missing = [int](Update-SgModelSummary) } catch { $missing = -1 }
            $miModels.Text = if ($missing -eq 0) { 'Model files...  (all found)' } elseif ($missing -gt 0) { ('Model files...  ({0} missing)' -f $missing) } else { 'Model files...' }
            $cur=if($script:Settings.Contains('PowerSaver')){[string]$script:Settings.PowerSaver}else{'Off'}
            $curLabel=($psLevels | Where-Object { $_[0] -eq $cur } | Select-Object -First 1)[1]
            foreach($it in $psMenuRef.DropDownItems){ if($it -is [System.Windows.Forms.ToolStripItem]){ $it.Checked = ($curLabel -and $it.Text.StartsWith($curLabel)) } }
        } catch {}
    })
    $optBtn=New-Object System.Windows.Forms.Button; $optBtn.Text=('&Options  ' + [char]0x25BE); $optBtn.Size=New-Object System.Drawing.Size(86,24); $optBtn.Location=New-Object System.Drawing.Point(950,13); $optBtn.FlatStyle='Flat'; $optBtn.BackColor=$cAccent; $optBtn.ForeColor=[System.Drawing.Color]::White; $head.Controls.Add($optBtn)
    $optBtn.Add_Click({ $sgOptionsMenu.Show($optBtn, 0, $optBtn.Height) })
    # Responsive header (v0.1.91/97): the title and subtitle on the left grow
    # with their text, while the BACKEND badge and the Options button used to
    # be anchored to the RIGHT edge - on a narrower window Windows slid them
    # LEFT until they sat on top of the version title. The whole right side
    # is placed by this handler: the button from the right edge, the badge
    # between title and button, clamped so it can never overlap the title.
    $sgHeadLayout = {
        try {
            $optBtn.Left = $head.ClientSize.Width - 25 - $optBtn.Width
            $x = $optBtn.Left - 14 - $backendBadge.Width
            $minX = $ttl.Right + 12
            if ($x -lt $minX) { $x = $minX }
            $backendBadge.Left = $x
        } catch {}
    }
    $head.Add_Resize($sgHeadLayout)
    & $sgHeadLayout
$miUpdate.Add_Click({
    $release=$null
    try {
        [System.Net.ServicePointManager]::SecurityProtocol=[System.Net.SecurityProtocolType]::Tls12
        $release=Invoke-RestMethod -Uri 'https://api.github.com/repos/kukomamasan/sootglass-studio/releases/latest' -Method Get -Headers @{Accept='application/vnd.github+json';'User-Agent'='Sootglass-Studio'} -TimeoutSec 8
    } catch { $release=$null }
    if($release -and $release.tag_name){
        $latestVersion=$null; $currentVersion=$null; $tagText=([string]$release.tag_name).TrimStart('v','V')
        if([version]::TryParse($tagText,[ref]$latestVersion) -and [version]::TryParse([string]$script:AppVersion,[ref]$currentVersion)){
            if($latestVersion -eq $currentVersion){[System.Windows.Forms.MessageBox]::Show("Sootglass is up to date (v$($script:AppVersion)).",'Sootglass updates',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null;return}
            if($latestVersion -lt $currentVersion){[System.Windows.Forms.MessageBox]::Show("This Sootglass build (v$($script:AppVersion)) is newer than the latest published release (v$tagText).",'Sootglass updates',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null;return}
            $answer=[System.Windows.Forms.MessageBox]::Show("A new Sootglass version is available: v$tagText (you have v$($script:AppVersion)). Download and install it now? Sootglass will close, replace the app files, keep config/models/outputs, and restart.",'Sootglass update available',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Information)
            if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return}
            $asset=@($release.assets | Where-Object { $_.name -eq 'Sootglass-Studio.zip' } | Select-Object -First 1)
            if(-not $asset){ $asset=@($release.assets | Where-Object { [string]$_.name -like 'Sootglass-Studio*.zip' } | Select-Object -First 1) }
            if(-not $asset -or -not $asset[0].browser_download_url){[System.Windows.Forms.MessageBox]::Show('This release does not include Sootglass-Studio.zip, so Sootglass cannot install it automatically.','Sootglass updater',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null;return}
            if($script:SgSelfUpdateBusy){ return }
            $script:SgSelfUpdateBusy=$true
            try {
                $tempRoot=Join-Path ([System.IO.Path]::GetTempPath()) ('Sootglass-Update-'+[guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
                $zipPath=Join-Path $tempRoot 'Sootglass-Studio.zip'
                # v0.3.45: uniform download UX - a small progress dialog with a
                # bar, MB read-out, ETA and Cancel, like every other download.
                $script:SgSelfUpdateCancel=$false
                $updDlg=New-Object System.Windows.Forms.Form
                $updDlg.Text='Updating Sootglass'; $updDlg.ClientSize=New-Object System.Drawing.Size(420,120); $updDlg.StartPosition='CenterParent'; $updDlg.FormBorderStyle='FixedDialog'; $updDlg.MaximizeBox=$false; $updDlg.MinimizeBox=$false; $updDlg.ControlBox=$false; $updDlg.ShowInTaskbar=$false
                $updLbl=New-Object System.Windows.Forms.Label; $updLbl.Location=New-Object System.Drawing.Point(12,10); $updLbl.Size=New-Object System.Drawing.Size(396,30); $updLbl.AutoEllipsis=$true; $updDlg.Controls.Add($updLbl)
                $updBar=New-Object System.Windows.Forms.ProgressBar; $updBar.Location=New-Object System.Drawing.Point(12,44); $updBar.Size=New-Object System.Drawing.Size(396,20); $updDlg.Controls.Add($updBar)
                $updBtn=Add-Button $updDlg 'Cancel download' 292 76 116 28; $updBtn.AccessibleName='Cancel Sootglass update'
                $updBtn.Add_Click({ $script:SgSelfUpdateCancel=$true; $updLbl.Text='Cancelling...'; $updBtn.Enabled=$false })
                $updLabelBase='Downloading Sootglass-Studio.zip'
                $updLbl.Text=$updLabelBase+'...'
                $updDlg.Show()
                try {
                    [void](Save-SgWebFile ([string]$asset[0].browser_download_url) $zipPath 180 {
                        param($bytesR,$totalR,$mbpsR)
                        $etaR=''; if($mbpsR -gt 0.01 -and $totalR -gt 0){ $etaR=' - about '+(Format-SgEta ((($totalR-$bytesR)/1MB)/$mbpsR))+' left' }
                        $updLbl.Text=($updLabelBase+': '+[math]::Round($bytesR/1MB,1)+' MB'+$(if($totalR -gt 0){' of '+[math]::Round($totalR/1MB,1)+' MB'})+$etaR)
                        if($totalR -gt 0){ $updBar.Value=[Math]::Min(100,[int](($bytesR*100)/$totalR)) }
                        [System.Windows.Forms.Application]::DoEvents()
                        return [bool]$script:SgSelfUpdateCancel
                    })
                } finally { try { $updDlg.Close(); $updDlg.Dispose() } catch {} }
                Test-SgZipDigest $zipPath $asset[0] -RequireDigest
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $archive=[System.IO.Compression.ZipFile]::OpenRead($zipPath)
                try {
                    $archiveNames=@($archive.Entries | ForEach-Object { $_.FullName })
                    $allowedNames=@('Sootglass-Studio.ps1','Sootglass-Studio.bat','Sootglass-Studio.vbs','README.txt')
                    if($archiveNames -notcontains 'Sootglass-Studio.ps1' -or @($archiveNames | Where-Object { $_ -notin $allowedNames }).Count -gt 0){throw 'The release ZIP contains unexpected files.'}
                } finally { $archive.Dispose() }
                $helperPath=Join-Path $tempRoot 'Install-Sootglass-Update.ps1'
                $helperBody=@'
param([int]$ProcessId,[string]$AppRoot,[string]$ZipPath,[string]$TempRoot)
$ErrorActionPreference='Stop'
try {
    $running=Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    # v0.3.46 NIT fix: bounded wait - a wedged main process must not hang the
    # helper forever; after 2 minutes it aborts and leaves the files alone.
    if($running){ if(-not $running.WaitForExit(120000)){ throw 'Sootglass did not close within 2 minutes - the update was aborted and nothing was changed.' } }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Add-Type -AssemblyName System.Windows.Forms
    $stage=Join-Path $TempRoot 'stage'
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath,$stage)
    $allowed=@('Sootglass-Studio.ps1','Sootglass-Studio.bat','Sootglass-Studio.vbs','README.txt')
    $backup=Join-Path $TempRoot 'backup'
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    # Record which files existed before the transaction. A rollback must
    # restore old files AND remove files that the new release introduced;
    # otherwise the app folder is left in a mixed old/new state.
    $existed=@{}
    foreach($name in $allowed){
        $current=Join-Path $AppRoot $name
        if(Test-Path -LiteralPath $current -PathType Leaf){
            $existed[$name]=$true
            Copy-Item -LiteralPath $current -Destination (Join-Path $backup $name) -Force
        } else { $existed[$name]=$false }
    }
    try {
        # Stage beside the destination first. A copy failure therefore
        # cannot leave a partially written live application file.
        foreach($name in $allowed){
            $source=Join-Path $stage $name
            if(-not (Test-Path -LiteralPath $source -PathType Leaf)){ continue }
            $dest=Join-Path $AppRoot $name
            $new=$dest+'.sgupdate-new'
            Copy-Item -LiteralPath $source -Destination $new -Force
            if((Get-Item -LiteralPath $new).Length -ne (Get-Item -LiteralPath $source).Length){ throw ('Staged update file is truncated: '+$name) }
        }
        foreach($name in $allowed){
            $new=(Join-Path $AppRoot $name)+'.sgupdate-new'
            if(-not (Test-Path -LiteralPath $new -PathType Leaf)){ continue }
            $dest=Join-Path $AppRoot $name
            if(Test-Path -LiteralPath $dest -PathType Leaf){ Remove-Item -LiteralPath $dest -Force }
            Move-Item -LiteralPath $new -Destination $dest -Force
        }
    }
    catch {
        foreach($name in $allowed){
            $dest=Join-Path $AppRoot $name
            $saved=Join-Path $backup $name
            if($existed[$name] -and (Test-Path -LiteralPath $saved -PathType Leaf)){
                Copy-Item -LiteralPath $saved -Destination $dest -Force
            } elseif(-not $existed[$name]){
                # The release introduced this file; it must not survive a
                # failed transaction when it did not exist before.
                Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            }
        }
        foreach($name in $allowed){ Remove-Item -LiteralPath ((Join-Path $AppRoot $name)+'.sgupdate-new') -Force -ErrorAction SilentlyContinue }
        throw
    }
    $launcher=Join-Path $AppRoot 'Sootglass-Studio.vbs'
    if(Test-Path -LiteralPath $launcher){Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList ('"'+$launcher+'"')}
} catch {
    [System.Windows.Forms.MessageBox]::Show(('Sootglass update failed: '+$_.Exception.Message),'Sootglass updater',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
} finally {Remove-Item -LiteralPath $TempRoot -Recurse -Force -ErrorAction SilentlyContinue}
'@
                Set-Content -LiteralPath $helperPath -Value $helperBody -Encoding UTF8
                # v0.3.53: the four paths were hand-quoted with "'"+$p+'"'.
                # A path ending in a backslash (e.g. a bare drive root as
                # AppRoot) makes the closing \" escape itself and breaks the
                # whole command line. Quote-ProcessArgument handles quoting.
                $helperArgs='-NoProfile -ExecutionPolicy Bypass -File '+(Quote-ProcessArgument $helperPath)+' -ProcessId '+[string]$PID+' -AppRoot '+(Quote-ProcessArgument $script:AppRoot)+' -ZipPath '+(Quote-ProcessArgument $zipPath)+' -TempRoot '+(Quote-ProcessArgument $tempRoot)
                $powershellExe=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
                Start-Process -FilePath $powershellExe -ArgumentList $helperArgs -WindowStyle Hidden | Out-Null
                [System.Windows.Forms.MessageBox]::Show("Sootglass v$tagText is downloaded. This window will close while the app files are replaced; Sootglass will restart when the update is complete.",'Sootglass updater',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
                # v0.3.45 (fix): clear the busy flag BEFORE closing - the main
                # window's FormClosing guard would otherwise veto the close and
                # deadlock the update helper (which waits for this process).
                $script:SgSelfUpdateBusy=$false
                $f.Close()
                return
            } catch {
                $script:SgSelfUpdateBusy=$false
                if($_.Exception.Message -like '*cancelled by user*'){
                    [System.Windows.Forms.MessageBox]::Show('Sootglass update cancelled. Nothing was changed - the running version is untouched.','Sootglass updater',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
                } else {
                    [System.Windows.Forms.MessageBox]::Show(('Sootglass could not download or prepare the update: '+$_.Exception.Message),'Sootglass updater',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null
                }
                if($tempRoot -and (Test-Path -LiteralPath $tempRoot)){Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue}
                return
            }
        } else {[System.Windows.Forms.MessageBox]::Show("Sootglass found release '$($release.tag_name)' but could not compare its version automatically.",'Sootglass updates',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null}
    } else {
        $answer=[System.Windows.Forms.MessageBox]::Show("Sootglass could not read the GitHub release feed. Open the releases page to check manually? The automatic updater needs publicly readable releases.",'Sootglass update check',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
        if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return}
    }
    try { Start-Process 'https://github.com/kukomamasan/sootglass-studio/releases/latest' } catch { [System.Windows.Forms.MessageBox]::Show('The releases page could not be opened. Go to the Sootglass repository on GitHub and open Releases.','Sootglass updates')|Out-Null }
})

    # Compact panels (v0.1.96): start at y=58 (header 50 + 8 gap) and are
    # 496 px tall - exactly the collapsed-content height. The action row,
    # status line and progress bar flow below the content instead of being
    # pinned to a fixed bottom edge.
    $left=New-Object System.Windows.Forms.Panel; $left.Location=New-Object System.Drawing.Point(18,58); $left.Size=New-Object System.Drawing.Size(600,430); $left.Anchor='Top,Bottom,Left'; $left.BackColor=$cCard; $f.Controls.Add($left)
    $right=New-Object System.Windows.Forms.Panel; $right.Location=New-Object System.Drawing.Point(634,58); $right.Size=New-Object System.Drawing.Size(366,430); $right.Anchor='Top,Bottom,Left,Right'; $right.BackColor=$cCard; $f.Controls.Add($right)
    # v0.3.46: WINDOW TEXTURE - a created image as a dimmed background for the
    # header and the two cards, so the window is not so dull looking. The
    # overlay is pre-composited once (image + dark veil); labels without an
    # explicit BackColor stay transparent and readable on top of it.
    $script:SgWindowTextureBitmap=$null
    function Set-SgWindowTexture {
        try {
            # v0.3.51 (user: 'the resizing gets really hard' after picking a
            # texture): the panels repaint continuously during a resize drag,
            # and Stretch re-samples the WHOLE source each frame. Double
            # buffering removes the flicker/repaint storm that made dragging
            # the window feel heavy.
            foreach($p in @($head,$left,$right)){
                $p.BackgroundImage=$null
                try { $p.GetType().GetProperty('DoubleBuffered',[System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($p,$true) } catch {}
            }
            if($script:SgWindowTextureBitmap){ try { $script:SgWindowTextureBitmap.Dispose() } catch {}; $script:SgWindowTextureBitmap=$null }
            $texPath=Get-AbsoluteAppPath ([string]$script:Settings.WindowTexturePath)
            $texDim=[string]$script:Settings.WindowTextureDim
            if($texDim -ne 'None' -and $texPath -and (Test-Path -LiteralPath $texPath -PathType Leaf)){
                $texImg=[System.Drawing.Image]::FromFile($texPath)
                try {
                    $texAlpha=55
                    switch($texDim){ 'Light' { $texAlpha=30 } 'Strong' { $texAlpha=78 } default { $texAlpha=55 } }
                    $texVeil=[int][Math]::Round(255*($texAlpha/100.0))
                    # v0.3.51: the composited copy is capped at a 1600 px
                    # long edge. The panels never display more than ~1000 px
                    # wide, so a full-resolution generated image (4 MP and
                    # up) was being bicubic-resampled to a 600x430 panel
                    # three times per frame during a resize drag - capping
                    # the copy makes the same paint nearly free with no
                    # visible quality loss.
                    $texScale=[Math]::Min(1.0,1600/[double][Math]::Max($texImg.Width,$texImg.Height))
                    $texOutW=[int][Math]::Round($texImg.Width*$texScale); $texOutH=[int][Math]::Round($texImg.Height*$texScale)
                    $texBmp=New-Object System.Drawing.Bitmap $texOutW,$texOutH
                    $texGr=[System.Drawing.Graphics]::FromImage($texBmp)
                    try {
                        $texGr.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                        $texGr.DrawImage($texImg,0,0,$texOutW,$texOutH)
                        $texBrush=New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($texVeil,10,13,20))
                        try { $texGr.FillRectangle($texBrush,0,0,$texBmp.Width,$texBmp.Height) } finally { $texBrush.Dispose() }
                    } finally { $texGr.Dispose() }
                    $script:SgWindowTextureBitmap=$texBmp
                    foreach($p in @($head,$left,$right)){ $p.BackgroundImageLayout='Stretch'; $p.BackgroundImage=$texBmp }
                } finally { $texImg.Dispose() }
            }
        } catch {}
    }
    # v0.3.13: subtle 1 px card outline (blends the old background stripes away
    # while keeping the two panels visually separated at any window size)
    $cCardBorder=[System.Drawing.Color]::FromArgb(45,52,66)
    $f.Add_Paint({ param($s,$e)
        try {
            $pen=New-Object System.Drawing.Pen($cCardBorder)
            $g=$e.Graphics
            [void]$g.DrawRectangle($pen,(($left.Left)-1),(($left.Top)-1),(($left.Width)+1),(($left.Height)+1))
            [void]$g.DrawRectangle($pen,(($right.Left)-1),(($right.Top)-1),(($right.Width)+1),(($right.Height)+1))
            $pen.Dispose()
        } catch {}
    }.GetNewClosure())
    # v0.3.47: the workspace layout invalidates ONCE after moving the panels
    # and controls. A separate full-form Invalidate on every Resize painted
    # the old positions first and was a major source of the resize flicker.
    try { $left.SuspendLayout() } catch {}
    try { $right.SuspendLayout() } catch {}
    # Controls are built before the form's first paint to avoid showing an
    # intermediate layout while the panels are being populated.
    # v0.2.2: the label box was 22 px tall for a single 9 pt line, so it
    # overlapped the widget below it by 4-5 px. WinForms keeps the label on
    # top (it was added first), which turned that strip into a dead click
    # zone over the top of the input underneath. A 16 px box clears every
    # row: the labels sit above their fields without touching them.
    # v0.3.11: AutoSize so a caption is NEVER clipped. A fixed-width label
    # cuts its text off at the box edge (the user saw 'missing text'); the
    # width argument is now only a minimum, the label grows to fit the text.
    function Add-Label($parent,[string]$text,[int]$x,[int]$y,[int]$w=200) { $l=New-Object System.Windows.Forms.Label; $l.Text=$text; $l.Location=New-Object System.Drawing.Point($x,$y); $l.Size=New-Object System.Drawing.Size($w,16); $l.AutoSize=$true; $l.TextAlign='MiddleLeft'; $l.ForeColor=$cMuted; $l.BackColor=[System.Drawing.Color]::Transparent; $parent.Controls.Add($l); return $l }
    function Add-TextBox($parent,[string]$value,[int]$x,[int]$y,[int]$w,[int]$h=26) { $t=New-Object System.Windows.Forms.TextBox; $t.Text=$value; $t.Location=New-Object System.Drawing.Point($x,$y); $t.Size=New-Object System.Drawing.Size($w,$h); $t.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $t.ForeColor=$cText; $t.BorderStyle='FixedSingle'; $parent.Controls.Add($t); return $t }
    function Add-Button($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h=29) { $b=New-Object System.Windows.Forms.Button; $b.Text=$text; $b.Location=New-Object System.Drawing.Point($x,$y); $b.Size=New-Object System.Drawing.Size($w,$h); $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0; $b.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $b.ForeColor=$cText; $parent.Controls.Add($b); return $b }

    Add-Label $left 'Prompt' 18 10 180 | Out-Null
    $historyLabel=Add-Label $left 'Recent' 255 10 48
    $historyPick=New-Object System.Windows.Forms.ComboBox; $historyPick.DropDownStyle='DropDownList'; $historyPick.Location=New-Object System.Drawing.Point(300,7); $historyPick.Size=New-Object System.Drawing.Size(150,25); $historyPick.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $historyPick.ForeColor=$cText; $left.Controls.Add($historyPick); Set-SgComboTheme $historyPick $left
    # v0.3.52 (user: 'there is no menu' - PrintWindow capture): this button
    # used to sit at x=411 on the TOP row, where the Recent combo (x=300,
    # 150 wide, added EARLIER = drawn ON TOP) completely covered it - the
    # history menu was unreachable since the v0.3.46 layout rework. It now
    # lives in the static second row beside 'Active options...' (the row
    # shifts up uniformly with the prompt via Get-SgElasticLeftControls,
    # which this button automatically joins).
    $resetHistoryCode=Add-Button $left 'History code...' 232 134 130 27
    # v0.3.52 (user: 'no button to set password when its unlocked'): the
    # button now shows the CURRENT state at a glance and refreshes whenever
    # the state changes (unlock, change code, reset, turn off).
    function Update-SgHistoryButtonText {
        # v0.3.52 (user: 'the prompt history options are not clear'): the
        # button says the CURRENT state in plain words. LOCKED = saved prompts
        # exist but are encrypted until you type the code; unlocked = saving
        # automatically; on (no code) = saving as plain text (NOT 'off' - the
        # old wording called this mode 'off' although prompts were saved!);
        # OFF = nothing is saved at all.
        $t='History code...'
        if(-not $script:HistoryEnabled){ $t='History: OFF' }
        elseif($script:LockedHistoryEnvelope){ $t='History: LOCKED' }
        elseif($script:HistoryPassphrase){ $t='History: unlocked' }
        elseif($script:HistoryPlaintextEnabled){ $t='History: on (no code)' }
        try { Set-SgButtonText $resetHistoryCode $t } catch {}
    }
    Update-SgHistoryButtonText
    # The button used to RESET the code directly - which DELETES the saved
    # history and gives no way to enter the existing code after skipping the
    # startup prompt (user: 'i dont get an option to enter the prompt
    # history code'). It is now a small menu: unlock, set new, turn off.
    function Show-SgHistoryCodeMenu([System.Windows.Forms.Form]$Owner) {
        # v0.3.52 (user: 'the prompt history options are not clear'): the menu
        # now opens with a PLAIN-WORDS status line (locked / unlocked / plain
        # text / off), then lists only the actions that make sense in that
        # state. Every action says in brackets what happens to the saved
        # prompts. The OFF state finally offers ways to turn history ON again
        # (with or without a code) instead of only 'set a new code'.
        $menu=New-Object System.Windows.Forms.ContextMenuStrip
        $isPlain = $script:HistoryEnabled -and $script:HistoryPlaintextEnabled -and (-not $script:HistoryPassphrase) -and (-not $script:LockedHistoryEnvelope)
        if ($script:LockedHistoryEnvelope) {
            $infoItem=$menu.Items.Add('History is LOCKED - your saved prompts are encrypted until you type the code.')
            $infoItem.Enabled=$false
            $enterItem=$menu.Items.Add('Type the code (unlock the saved prompts)...')
            $enterItem.Add_Click({ Unlock-SgHistoryAfterShow })
        } elseif ($isPlain) {
            $infoItem=$menu.Items.Add('History is ON without a code - prompts are saved as PLAIN TEXT in settings.json.')
            $infoItem.Enabled=$false
        } elseif ($script:HistoryPassphrase) {
            $infoItem=$menu.Items.Add('History is UNLOCKED - every prompt is saved automatically.')
            $infoItem.Enabled=$false
            # v0.3.52: with the code entered, the code can be CHANGED without
            # losing anything - the in-memory history is re-encrypted with the
            # new code on the next save. Old image-info panels keep needing
            # the OLD code (their sidecars stay encrypted with it).
            $changeItem=$menu.Items.Add('Change the code (keeps all saved prompts)...')
            $changeItem.Add_Click({
                $newCode=Get-SgHistoryPassphrase $true 'new history' $Owner
                if(-not $newCode){ return }
                $script:HistoryPassphrase=$newCode
                $script:HistoryPasswordVerifier=Protect-SgPayload 'Sootglass-HISTORY-PASSWORD-CHECK-V1' $newCode
                $script:Settings.HistoryPromptAsked=$true
                try { [void](Save-Settings) } catch { [System.Windows.Forms.MessageBox]::Show(('The new code could not be saved: '+$_.Exception.Message),'History code',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null; return }
                Update-SgHistoryButtonText
                [System.Windows.Forms.MessageBox]::Show('Done. All saved prompts are now protected by the new code.'+"`r`n`r`n"+'Images generated BEFORE this change still need the OLD code when you open their info panel.','Code changed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            })
        } else {
            $infoItem=$menu.Items.Add('History is OFF - your prompts are NOT saved.')
            $infoItem.Enabled=$false
            $onItem=$menu.Items.Add('Turn history ON with a code (prompts saved encrypted)...')
            $onItem.Add_Click({ if(Reset-SgHistoryPassword $Owner -TurnOn){ try { Update-SgHistoryButtonText } catch {};[System.Windows.Forms.MessageBox]::Show('History is ON with a code. Your prompts are saved encrypted from now on.','History enabled',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null } })
            $onPlainItem=$menu.Items.Add('Turn history ON without a code (prompts saved as plain text)...')
            $onPlainItem.Add_Click({
                $answer=[System.Windows.Forms.MessageBox]::Show('History turns ON. Prompts are saved in plain text in settings.json - anyone who can read that file can read your prompts. Continue?','History without a code',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
                if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return}
                $script:HistoryEnabled=$true
                $script:HistoryPlaintextEnabled=$true
                $script:HistoryLocked=$false
                $script:LockedHistoryEnvelope=$null
                $script:Settings.HistoryPromptAsked=$true
                try { [void](Save-Settings) } catch { try { [void](Write-SgErrorLog 'Settings could not be saved' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
                try { $historyPick.Items.Clear() } catch {}
                try { Update-SgHistoryButtonText } catch {}
                [System.Windows.Forms.MessageBox]::Show('History is ON without a code. Your prompts are saved as plain text.','History enabled',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            })
        }
        if ($script:HistoryPassphrase -or $script:LockedHistoryEnvelope -or $isPlain) {
            $newText='Set a new code (saved prompts are DELETED)...'
            if($isPlain){ $newText='Add a code (future prompts encrypted; the current list is DELETED)...' }
            $newItem=$menu.Items.Add($newText)
            $newItem.Add_Click({ if(Reset-SgHistoryPassword $Owner){$script:Settings.PromptHistory=@();$historyPick.Items.Clear();try { Update-SgHistoryButtonText } catch {};[System.Windows.Forms.MessageBox]::Show('Done. The new code is set and the prompt list starts empty.','History code',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null} })
        }
        if ($script:HistoryEnabled) {
            $offItem=$menu.Items.Add('Turn history OFF (stops saving and DELETES saved prompts)...')
            $offItem.Add_Click({ if(Disable-SgHistory){$historyPick.Items.Clear();try { Update-SgHistoryButtonText } catch {};[System.Windows.Forms.MessageBox]::Show('History is OFF. From now on nothing is saved. Turn it back on any time from this button.','History off',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null} })
        }
        $menu.Show($resetHistoryCode, 0, $resetHistoryCode.Height)
        Update-SgHistoryButtonText
    }
    $resetHistoryCode.Add_Click({ Show-SgHistoryCodeMenu $f })
    $resetHistoryCode.Enabled=$true
    foreach($oldPrompt in @($history | Select-Object -First 10)){[void]$historyPick.Items.Add([string]$oldPrompt)}
    $paste=Add-Button $left 'Paste' 459 7 75 27
    $paste.Enabled=$true
    # Prompt box (v0.3.46, user: 'if the prompt window could be a fixed
    # size, we could have buttons on the right of it'): FIXED 360x96 - it
    # no longer stretches on resize, and Generate / Layout / Open output
    # live stacked in the space beside it (Update-SgWorkspaceLayout).
    $prompt=New-Object System.Windows.Forms.TextBox; $prompt.Multiline=$true; $prompt.MaxLength=20000; $prompt.AcceptsReturn=$true; $prompt.AcceptsTab=$false; $prompt.ScrollBars='Vertical'; $prompt.Location=New-Object System.Drawing.Point(18,34); $prompt.Size=New-Object System.Drawing.Size(360,96); $prompt.Anchor='Top,Left'; $prompt.Font=New-Object System.Drawing.Font('Segoe UI',10); $prompt.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $prompt.ForeColor=$cText; $prompt.BorderStyle='FixedSingle'; $left.Controls.Add($prompt)
    $prompt.ReadOnly=$false
    $paste.Add_Click({ try { if ([System.Windows.Forms.Clipboard]::ContainsText()) { $clipText=[System.Windows.Forms.Clipboard]::GetText(); $prompt.Text=$clipText; $status.Text=('Pasted {0} characters from clipboard.' -f $clipText.Length) } else { $status.Text='The clipboard does not contain any text.' } } catch { [System.Windows.Forms.MessageBox]::Show('Clipboard text could not be read.','Clipboard') | Out-Null } })
    $historyPick.Add_SelectedIndexChanged({if($historyPick.SelectedIndex -ge 0){$prompt.Text=[string]$historyPick.SelectedItem}})
    function Unlock-SgHistoryAfterShow {
        # The history code prompt appears after the main window is visible, so
        # it opens in context over Sootglass instead of floating alone at startup.
                if (-not $script:LockedHistoryEnvelope) { return }
        while ($true) {
            $candidate = Get-SgHistoryPassphrase $false 'history' $f
            if ($candidate) {
                # v0.3.52 (user: 'no code prompt after restart - and it has
                # happened before, not every time'): the old ONE try/catch
                # wrapped the whole unlock, and its catch nulled the code the
                # user had JUST typed correctly whenever anything after the
                # password check failed (a UI hiccup on the Recent list).
                # The app then sat in a corrupted state (enabled, unlocked,
                # no code) whose save branch dropped the verifier AND the
                # encrypted envelope from settings.json - the next start had
                # nothing to prompt for and the history was gone. The
                # password check is now its own try: the session state is
                # only mutated after the code is proven right, and UI
                # failures are logged instead of undoing a correct unlock.
                $sgPlain = $null
                try { $sgPlain = Unprotect-SgPayload ([string]$script:LockedHistoryEnvelope) $candidate } catch { $sgPlain = $null }
                if ($null -ne $sgPlain) {
                    $sgItems=@()
                    # v0.3.52: flatten - ConvertFrom-Json in PS 5.1 hands back
                    # the JSON array as ONE nested Object[] (see
                    # Get-SgFlatHistoryItems); the old @() wrap kept the blob
                    # and corrupted the history.
                    try { $sgItems=@(Get-SgFlatHistoryItems ($sgPlain | ConvertFrom-Json)) } catch { $sgItems=@() }
                    $script:HistoryPassphrase = $candidate
                    $script:Settings.PromptHistory = $sgItems
                    $script:HistoryLocked = $false
                    $script:LockedHistoryEnvelope = $null
                    try {
                        $historyPick.Items.Clear()
                        foreach($oldPrompt in @($sgItems | Select-Object -First 10)){ [void]$historyPick.Items.Add([string]$oldPrompt) }
                        # Legacy CPU fallback migration (same as in
                        # Load-Settings, which returns early while the history
                        # is locked).
                        if ($script:Settings.Backend -eq 'CPU' -and -not [bool]$script:Settings.BackendSelectionSaved) { $script:Settings.Backend = 'Auto' }
                        try { Update-SgHistoryButtonText } catch {}
                    } catch { try { [void](Write-SgErrorLog 'History unlock UI update failed' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.GetType().FullName+': '+$_.Exception.Message)) } catch {} }
                    return
                }
            }
            $choice = Show-SgHistoryRecoveryChoice
            if($choice -eq 'retry'){continue}
            if($choice -eq 'skip'){$script:HistoryLocked=$true;$script:Settings.PromptHistory=@();[System.Windows.Forms.MessageBox]::Show('Sootglass will not save prompts this session - the Recent list and the image-info panel stay empty for them. Your saved prompts stay locked and are preserved. You can enter the code later via the History button (second row of the left panel, next to ''Active options...'').','History locked')|Out-Null;return}
            if($choice -eq 'reset'){if(Reset-SgHistoryPassword $f){$historyPick.Items.Clear();try { Update-SgHistoryButtonText } catch {};return};continue}
            if($choice -eq 'disable'){if(Disable-SgHistory){$historyPick.Items.Clear();try { Update-SgHistoryButtonText } catch {};return};continue}
            if($choice -eq 'plaintext'){if(Disable-SgHistoryPassword){$historyPick.Items.Clear();try { Update-SgHistoryButtonText } catch {};[System.Windows.Forms.MessageBox]::Show('The locked history was deleted. New recent prompts will be saved without encryption.','History code off',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null;return};continue}
        }
    }

    # (v0.1.97, user: the image-settings heading was unnecessary - the row
    # now starts directly with the Generation... button.)
    $negInitial=if([string]$script:Settings.NegativePrompt){'Negative prompt: set'}else{'Negative prompt: not set'}
    # v0.3.46 (user, outline fix part 2): this label was left at the OLD
    # caption row y=163 when the captions moved to 160 - its 21px AutoSize
    # box (opaque) painted over the Photorealistic combo's white top border
    # from x108 rightward (user: 'you did not fix the outline on the
    # boxes'). Aligned to the caption row; Add-Label is now transparent so
    # no caption can ever erase a border again.
    $negState=Add-Label $left $negInitial 108 160 240
    # v0.3.46 AUDIT FIX (user: 'audit active options - i saw some errors'):
    # the button tooltip promised negative prompt / sampler / scheduler, but
    # the summary never showed them; PowerSaver Gentle/'Max saving' change
    # how every run executes yet were invisible; and tae preview was claimed
    # even when models\taesd.safetensors is missing (the engine then falls
    # back to proj). Everything below mirrors the engine-args rules.
    function Get-SgEnabledOptionsSummary {
        $enabledOptions=New-Object 'System.Collections.Generic.List[string]'
        $sumNeg=[string]$script:Settings.NegativePrompt
        if($sumNeg.Trim()){
            $sumNegFlat=($sumNeg -replace '\s*\r?\n+\s*',', ').Trim()
            if([bool]$script:Settings.SafeMode){
                if($sumNegFlat -notmatch '(?i)\b(nsfw|nude|naked)\b'){ $sumNegFlat=($sumNegFlat.Trim(', ')+', nsfw, nude, naked, explicit, gore').Trim(', ') }
                $enabledOptions.Add('Negative prompt (Content filter adds safety terms): '+$sumNegFlat)
            } else {
                $enabledOptions.Add('Negative prompt: '+$sumNegFlat)
            }
        } elseif([bool]$script:Settings.SafeMode){
            $enabledOptions.Add('Content filter (adds safety terms to the negative prompt)')
        }
        $sumSampler=[string]$script:Settings.SamplingMethod
        if($sumSampler -and $sumSampler -notmatch '^Default \('){$enabledOptions.Add('Sampler: '+$sumSampler)}
        $sumSched=[string]$script:Settings.Scheduler
        if($sumSched -and $sumSched -notmatch '^Default \('){$enabledOptions.Add('Scheduler: '+$sumSched)}
        switch([string]$script:Settings.PowerSaver){
            'Gentle' {$enabledOptions.Add('Power saver: Gentle (engine runs below-normal priority)')}
            'Max saving' {$enabledOptions.Add('Power saver: Max saving (engine runs lowest priority)')}
        }
        if([string]$script:Settings.SageAttention -eq '1'){$enabledOptions.Add('SageAttention')}
        if([string]$script:Settings.AutoFit -eq '1'){$enabledOptions.Add('Auto-fit components to available memory')}
        if([string]$script:Settings.CacheMode -eq 'easycache'){$enabledOptions.Add('EasyCache step cache')}
        if([string]$script:Settings.LivePreview -eq '1' -and [string]$script:Settings.PreviewMethod -ne 'none'){
            $previewMethod=[string]$script:Settings.PreviewMethod
            $previewInterval=[string]$script:Settings.PreviewInterval
            if($previewMethod -eq 'tae' -and -not (Test-Path -LiteralPath (Get-AbsoluteAppPath 'models\taesd.safetensors') -PathType Leaf)){
                $enabledOptions.Add("Live preview (proj - tae selected but models\taesd.safetensors is missing, every $previewInterval steps)")
            } else {
                $enabledOptions.Add("Live preview ($previewMethod, every $previewInterval steps)")
            }
        }
        $guidanceValue=0.0
        if([double]::TryParse(([string]$script:Settings.Guidance).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$guidanceValue)){
            $enabledOptions.Add("Custom guidance ($($script:Settings.Guidance))")
        }
        switch([string]$script:Settings.Circular){
            'xy' {$enabledOptions.Add('Tileable output (both axes)')}
            'x' {$enabledOptions.Add('Tileable output (width)')}
            'y' {$enabledOptions.Add('Tileable output (height)')}
        }
        $samplerRng=[string]$script:Settings.SamplerRng
        if($samplerRng -in @('std_default','cuda','cpu')){$enabledOptions.Add("Sampler RNG ($samplerRng)")}
        $maxVram=0.0
        if([double]::TryParse(([string]$script:Settings.MaxVram).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$maxVram) -and $maxVram -ge 0 -and -not [double]::IsInfinity($maxVram) -and -not [double]::IsNaN($maxVram)){
            if($maxVram -eq 0){$enabledOptions.Add('Max VRAM: live free VRAM (0 GiB)')}
            else {$enabledOptions.Add("Max VRAM: $($script:Settings.MaxVram) GiB")}
        }
        if([string]$script:Settings.EagerLoad -eq '1'){$enabledOptions.Add('Eager load')}
        if([string]$script:Settings.DisablePrefetch -eq '1'){$enabledOptions.Add('Disable weight prefetch')}
        # Mirror the engine's LoRA application rules (see the loraTags build
        # in the run path: unusable stem, unparsable or out-of-range strength,
        # missing file are all SILENTLY SKIPPED there) - only list what will
        # actually be applied, and say so for the rest.
        $appliedLoras=New-Object 'System.Collections.Generic.List[string]'
        $skippedLoras=New-Object 'System.Collections.Generic.List[string]'
        foreach($entry in ([string]$script:Settings.LoraSelection -split '\|')) {
            if($entry -match '^([^:]+):(.+)$'){
                $sumLoraStem=$Matches[1].Trim(); $sumLoraVal=0.0
                $sumLoraOk = $sumLoraStem -and -not ($sumLoraStem -match '[<>\r\n]') -and [double]::TryParse(([string]$Matches[2]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sumLoraVal) -and $sumLoraVal -gt 0 -and $sumLoraVal -le 1.5
                if($sumLoraOk){
                    $sumLoraDir=Ensure-SgLoraDir
                    $sumLoraPath=''
                    if($sumLoraDir){ $sumLoraPath = Join-Path $sumLoraDir ($sumLoraStem+'.safetensors') }
                    if(-not $sumLoraPath -or -not (Test-Path -LiteralPath $sumLoraPath -PathType Leaf)){ $sumLoraOk=$false; $sumLoraWhy='file missing' }
                    elseif(-not (Test-SgLoraFileValid $sumLoraPath)){ $sumLoraOk=$false; $sumLoraWhy='not a valid safetensors file' }
                    else { $sumLoraWhy='' }
                } else { $sumLoraWhy='strength out of range' }
                if($sumLoraOk){ $appliedLoras.Add(($sumLoraStem+' (strength '+([string]$sumLoraVal)+')')) }
                else { $skippedLoras.Add(($sumLoraStem+' - '+$sumLoraWhy)) }
            }
        }
        if($appliedLoras.Count -gt 0){$enabledOptions.Add('LoRAs: '+($appliedLoras -join ', '))}
        foreach($sumSkip in $skippedLoras){$enabledOptions.Add('LoRA selected but skipped ('+$sumSkip+')')}
        if($enabledOptions.Count -eq 0){return 'No optional features are currently enabled.'}
        return "Enabled options:`r`n`r`n- "+($enabledOptions -join "`r`n- ")
    }
    function Show-SgGenerationOptionsDialog {
        # v0.3.11 LAYOUT REWRITE: this dialog used to be ONE 560x1136 px
        # column - taller than most screens (1080p included) - with every
        # section stacked end to end. It also had real defects: the
        # 'Distilled guidance' caption sat 160 px above its own text box and
        # overlapped the 'Step cache' row, several long checkbox captions were
        # clipped (the text ran past the control width), and the main window
        # had no caption at all above the speed-mode dropdown.
        # NOW: a TABBED dialog (Image & sampler / LoRA / Speed & memory /
        # Advanced tuning) that fits on any screen, every caption next to its
        # own control, and every long caption auto-sized so nothing is cut.
        $g=New-Object System.Windows.Forms.Form
        $g.Text='Generation options'; $g.ClientSize=New-Object System.Drawing.Size(640,560); $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false; $g.MinimizeBox=$false; $g.ShowInTaskbar=$false
        $g.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
        # Auto-size helper: a caption that is too short for its text is
        # CLIPPED (the user sees 'missing text'); AutoSize makes the control
        # exactly as wide as the text, so it can never be cut.
        function Add-AutoLabel($parent,[string]$text,[int]$x,[int]$y) {
            $l=New-Object System.Windows.Forms.Label; $l.Text=$text; $l.Location=New-Object System.Drawing.Point($x,$y); $l.AutoSize=$true; $l.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $parent.Controls.Add($l); return $l
        }
        function Add-WrapLabel($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h) {
            $l=New-Object System.Windows.Forms.Label; $l.Text=$text; $l.Location=New-Object System.Drawing.Point($x,$y); $l.Size=New-Object System.Drawing.Size($w,$h); $l.ForeColor=[System.Drawing.Color]::FromArgb(110,124,148); $parent.Controls.Add($l); return $l
        }
        function Add-Check($parent,[string]$text,[int]$x,[int]$y,[int]$w) {
            $c=New-Object System.Windows.Forms.CheckBox; $c.Text=$text; $c.Location=New-Object System.Drawing.Point($x,$y); $c.AutoSize=$true; $c.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $parent.Controls.Add($c); return $c
        }
        $dlgTip=New-Object System.Windows.Forms.ToolTip; $dlgTip.AutoPopDelay=300000; $dlgTip.InitialDelay=200; Add-SgTipDispose $dlgTip $g
        # TABS: one section per tab, so the dialog is short and each section
        # is readable instead of one endless scroll of controls.
        $tabs=New-Object System.Windows.Forms.TabControl; $tabs.Location=New-Object System.Drawing.Point(10,8); $tabs.Size=New-Object System.Drawing.Size(620,496); $tabs.Font=New-Object System.Drawing.Font('Segoe UI',9); $tabs.TabIndex=0; $tabs.AccessibleName='Generation option categories'; $g.Controls.Add($tabs)
        $tabMain=New-Object System.Windows.Forms.TabPage; $tabMain.Text='Image & sampler'; $tabMain.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $tabMain.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $tabMain.AutoScroll=$true; $tabs.TabPages.Add($tabMain)
        $tabLora=New-Object System.Windows.Forms.TabPage; $tabLora.Text='LoRA'; $tabLora.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $tabLora.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $tabLora.AutoScroll=$true; $tabs.TabPages.Add($tabLora)
        $tabSpeed=New-Object System.Windows.Forms.TabPage; $tabSpeed.Text='Speed & memory'; $tabSpeed.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $tabSpeed.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $tabSpeed.AutoScroll=$true; $tabs.TabPages.Add($tabSpeed)
        $tabTune=New-Object System.Windows.Forms.TabPage; $tabTune.Text='Advanced tuning'; $tabTune.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $tabTune.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $tabTune.AutoScroll=$true; $tabs.TabPages.Add($tabTune)
        # ---------------- TAB 1: negative prompt + sampler/scheduler -------
        Add-AutoLabel $tabMain 'Negative prompt' 12 8 | Out-Null
        Add-WrapLabel $tabMain 'What the image should NOT contain - e.g. blurry, extra fingers, watermark. Leave it empty for none.' 12 26 576 32 | Out-Null
        $box=New-Object System.Windows.Forms.TextBox; $box.AccessibleName='Negative prompt'; $box.TabIndex=1; $box.MaxLength=20000; $box.Multiline=$true; $box.ScrollBars='Vertical'; $box.Text=[string]$script:Settings.NegativePrompt; $box.Location=New-Object System.Drawing.Point(12,62); $box.Size=New-Object System.Drawing.Size(320,92); $box.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $box.ForeColor=$cText; $box.BorderStyle='FixedSingle'; $tabMain.Controls.Add($box)
        $dlgTip.SetToolTip($box,'What the image should NOT contain - e.g. blurry, extra fingers,'+"`r`n"+'watermark. Empty is fine.')
        Add-AutoLabel $tabMain 'Sampler' 12 164 | Out-Null
        $optSampler=New-Object System.Windows.Forms.ComboBox; $optSampler.AccessibleName='Sampler'; $optSampler.TabIndex=2; $optSampler.DropDownStyle='DropDownList'; $optSampler.Location=New-Object System.Drawing.Point(12,184); $optSampler.Size=New-Object System.Drawing.Size(200,26); $optSampler.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $optSampler.ForeColor=$cText
        foreach($s in @('Default (euler)','euler','euler_a','heun','dpm2','dpm++2s_a','dpm++2m','dpm++2mv2','ipndm','ipndm_v','lcm','ddim_trailing','tcd','res_multistep','res_2s','er_sde','euler_cfg_pp','euler_a_cfg_pp','euler_ge','dpm++2m_sde','dpm++2m_sde_bt','lms')){[void]$optSampler.Items.Add($s)}
        $storedSampler=[string]$script:Settings.SamplingMethod; if($storedSampler -eq 'Default (model)'){$storedSampler='Default (euler)'}
        $optSampler.SelectedItem=$storedSampler; if($optSampler.SelectedIndex -lt 0){$optSampler.SelectedIndex=0}; $tabMain.Controls.Add($optSampler); Set-SgComboTheme $optSampler $tabMain
        Add-AutoLabel $tabMain 'Scheduler' 300 164 | Out-Null
        $optSched=New-Object System.Windows.Forms.ComboBox; $optSched.AccessibleName='Scheduler'; $optSched.TabIndex=3; $optSched.DropDownStyle='DropDownList'; $optSched.Location=New-Object System.Drawing.Point(300,184); $optSched.Size=New-Object System.Drawing.Size(280,26); $optSched.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $optSched.ForeColor=$cText
        foreach($s in @('Default (Euler/discrete, shift 5)','discrete','karras','exponential','ays','gits','sgm_uniform','simple','smoothstep','kl_optimal','lcm','bong_tangent','ltx2','logit_normal','flux2','flux','beta','llada_image')){[void]$optSched.Items.Add($s)}
        $storedSched=[string]$script:Settings.Scheduler; if($storedSched -eq 'Default (model)'){$storedSched='Default (Euler/discrete, shift 5)'}
        $optSched.SelectedItem=$storedSched; if($optSched.SelectedIndex -lt 0){$optSched.SelectedIndex=0}; $tabMain.Controls.Add($optSched); Set-SgComboTheme $optSched $tabMain
        # Plain-language descriptions: shown inline below each dropdown and on
        # hover, updated as the user browses the lists.
        $samplerDescriptions=@{
          'Default (euler)'="Uses the engine's default for this model: euler. Recommended."
          'euler'='Simple, reliable all-rounder; good at any step count.'
          'euler_a'='Ancestral euler: adds randomness each step - more variety, but the same seed can give slightly different images.'
          'heun'='More accurate per step, but roughly twice the work per step.'
          'dpm2'='Deterministic second-order solver: crisp, sensitive to step count.'
          'dpm++2s_a'='Ancestral second-order solver: sharp detail with some randomness.'
          'dpm++2m'='Fast, converging solver; very good quality at moderate steps. Verified in-house: same detail as euler at HALF the steps (~40% less time).'
          'dpm++2mv2'='Improved variant of dpm++2m, often a little more detail.'
          'ipndm'='Improved pseudo-numerical method: smooth and conservative.'
          'ipndm_v'='Variant of ipndm with a different update schedule.'
          'lcm'='Latent Consistency sampling: tuned for very few steps (4-8) on distilled models.'
          'ddim_trailing'='DDIM with trailing steps: stable, predictable output.'
          'tcd'='Trailing consistency distillation: very fast at low step counts.'
          'res_multistep'='Resolution multistep solver: detailed but slower.'
          'res_2s'='Two-step variant of the resolution multistep solver.'
          'er_sde'='Exponential reverse-time SDE: often softer, painterly detail.'
          'euler_cfg_pp'='Euler with CFG++ guidance handling; can reduce burning at high CFG.'
          'euler_a_cfg_pp'='Ancestral euler with CFG++ guidance handling.'
          'euler_ge'='Euler with geometric extrapolation.'
          'dpm++2m_sde'='DPM++ 2M SDE: often softer, painterly texture.'
          'dpm++2m_sde_bt'='DPM++ 2M SDE backtrack: fewer artefacts, slightly slower.'
          'lms'='Linear multistep solver: classic, conservative.'
        }
        $schedulerDescriptions=@{
          'Default (Euler/discrete, shift 5)'="Uses the Sootglass engine default: Euler sampling with the discrete flow scheduler and shift 5. Recommended."
          'discrete'='Classic discrete sigma schedule (the traditional default).'
          'karras'='Karras schedule: sharper texture on fine detail near the end; often sharper texture at the same step count. Verified in-house: sharper than the default schedule at the same step count.'
          'exponential'='Exponential sigma spacing: smooth, even denoising.'
          'ays'='Align Your Steps: CAUTION - verified incompatible with second-order samplers (dpm++2m family) on this engine: the render continues WITHOUT the scheduler and can come out blank. Use with euler only.'
          'gits'='GITS: trained step distribution, good quality at low step counts.'
          'sgm_uniform'='Uniform schedule from the SGM paper: even coverage of the range.'
          'simple'='Plain uniform sigma spacing.'
          'smoothstep'='Smoothstep spacing: gentler start and finish.'
          'kl_optimal'='Schedule from KL-divergence optimization research.'
          'lcm'='LCM schedule: matches the latent-consistency samplers.'
          'bong_tangent'='Tangent spacing: fewer jumps between step sizes.'
          'ltx2'='LTX-2 schedule, tuned for video-style models.'
          'logit_normal'='Logit-normal spacing: even weight to the middle steps.'
          'flux2'='Schedule tuned for the newer Flux models; a good fit for this engine.'
          'flux'='Original Flux schedule.'
          'beta'='Beta-distribution spacing: modern alternative, often good detail.'
          'llada_image'='Schedule tuned for the LLaDA image model.'
        }
        $samplerDesc=New-Object System.Windows.Forms.Label; $samplerDesc.Location=New-Object System.Drawing.Point(12,214); $samplerDesc.Size=New-Object System.Drawing.Size(280,92); $samplerDesc.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $tabMain.Controls.Add($samplerDesc)
        $schedDesc=New-Object System.Windows.Forms.Label; $schedDesc.Location=New-Object System.Drawing.Point(300,214); $schedDesc.Size=New-Object System.Drawing.Size(280,92); $schedDesc.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $tabMain.Controls.Add($schedDesc)
        $samplerDesc.Text=[string]$samplerDescriptions[[string]$optSampler.SelectedItem]
        $schedDesc.Text=[string]$schedulerDescriptions[[string]$optSched.SelectedItem]
        $dlgTip.SetToolTip($optSampler,$samplerDesc.Text); $dlgTip.SetToolTip($optSched,$schedDesc.Text)
        $optSampler.Add_SelectedIndexChanged({ $samplerDesc.Text=[string]$samplerDescriptions[[string]$optSampler.SelectedItem]; $dlgTip.SetToolTip($optSampler,$samplerDesc.Text) })
        $optSched.Add_SelectedIndexChanged({ $schedDesc.Text=[string]$schedulerDescriptions[[string]$optSched.SelectedItem]; $dlgTip.SetToolTip($optSched,$schedDesc.Text) })
        Add-WrapLabel $tabMain "'Default (euler)' and 'Default (Euler/discrete, shift 5)' use the engine's MOSS-Image defaults - recommended unless you want to experiment." 12 314 576 32 | Out-Null
        # Sootglass is a GUI front-end for the sd-cli command-line engine: optionally
        # log the exact command line before every run (full transparency).
        $cmdCheck=Add-Check $tabMain 'Show the exact sd-cli command line in the log' 12 352 576
        $cmdCheck.AccessibleName='Show exact engine command line in log'; $cmdCheck.TabIndex=4
        $cmdCheck.Checked= (-not $script:Settings.Contains('ShowEngineCommandLine')) -or ([string]$script:Settings.ShowEngineCommandLine -eq '1')
        $safeCheck=Add-Check $tabMain 'Enable content filter (sexual, gore/violence, self-harm)' 12 380 576
        $safeCheck.AccessibleName='Optional content filter'; $safeCheck.TabIndex=5
        $safeCheck.Checked = [bool]$script:Settings.SafeMode
        $safeNote=Add-WrapLabel $tabMain 'Optional filter: blocks common sexual, graphic violence/gore and self-harm terms when selected. A separate safety check always blocks sexualized minors. If a subject described as a teen is an adult, specify 18+.' 12 404 576 44
        $wrapFlags=[System.Windows.Forms.TextFormatFlags]::WordBreak -bor [System.Windows.Forms.TextFormatFlags]::TextBoxControl
        $safeNoteHeight=[System.Windows.Forms.TextRenderer]::MeasureText($safeNote.Text,$safeNote.Font,(New-Object System.Drawing.Size(576,1000)),$wrapFlags).Height
        $safeNote.Height=[Math]::Max(44,$safeNoteHeight+2)
        $dlgTip.SetToolTip($cmdCheck,'Log the exact sd-cli command line Sootglass runs for every image,'+"`r`n"+'so you can see every setting.')
        $dlgTip.SetToolTip($safeCheck,'Optional filter for general adult sexual content, graphic violence/gore'+"`r`n"+'and self-harm. Minor safety remains active when this is off.')
        # ---------------- TAB 2: LoRA ----------------------------------------
        # v0.3.8 LoRA group: files come from models\loras (stems must be
        # usable inside the engine's <lora:stem:strength> prompt tag).
        Add-AutoLabel $tabLora 'LoRA models (optional trained add-ons)' 12 8 | Out-Null
        # v0.3.46 (user): '?' opens the noob manual for the whole LoRA flow.
        $loraHelp=Add-Button $tabLora '?' 564 6 28 27
        $loraHelp.Add_Click({ Show-SgManualExplainer $g 'LoRA - the short manual' (Get-SgLoraManualText $loraDirAbs) })
        $dlgTip.SetToolTip($loraHelp,'NEW TO LoRAs? Opens a short manual: what a LoRA is, how to use one,'+"`r`n"+'what Strength does, how LoRA and prompt interact.')
        $loraFiles=Get-SgLoraFiles
        $loraStems=@(); foreach($lf in $loraFiles){ $loraStems += [string]$lf.Stem }
        $loraDirAbs=Ensure-SgLoraDir
        $loraList=New-Object System.Windows.Forms.CheckedListBox; $loraList.AccessibleName='Available LoRA models'; $loraList.TabIndex=0; $loraList.CheckOnClick=$true; $loraList.Location=New-Object System.Drawing.Point(12,32); $loraList.Size=New-Object System.Drawing.Size(320,170); $loraList.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $loraList.ForeColor=$cText; $loraList.BorderStyle='FixedSingle'
        # v0.3.46: broken files (not safetensors / truncated) are flagged RIGHT
        # HERE - ticking one used to kill the whole run at the engine. The
        # flag is a warning sign in the item text (a CheckedListBox item is
        # a string and cannot be coloured - see Get-SgLoraItemText).
        $loraWarnColor=[System.Drawing.Color]::FromArgb(224,122,122)
        $brokenLoraStems=@(Get-SgBrokenLoraStems)
        foreach($ls in $loraStems){ [void]$loraList.Items.Add((Get-SgLoraItemText $ls $brokenLoraStems),$false) }
        # Restore saved selections/strengths; files deleted since are dropped.
        $loraStrengths=@{}
        foreach($entry in ([string]$script:Settings.LoraSelection -split '\|')) {
            if($entry -match '^([^:]+):(.+)$'){
                $ls2=$Matches[1]; $lv=0.0
                if($loraStems -contains $ls2 -and [double]::TryParse(([string]$Matches[2]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$lv)){ $loraStrengths[$ls2]=[Math]::Max(0.0,[Math]::Min(1.5,$lv)) }
            }
        }
        for($li=0;$li -lt $loraList.Items.Count;$li++){ $liS=Get-SgLoraStem ([string]$loraList.Items[$li]); if($loraStrengths.Contains($liS)){ $loraList.SetItemChecked($li,$true) } }
        $tabLora.Controls.Add($loraList)
        # v0.3.46 (user: 'explain it a lot'): noob-grade LoRA hints.
        $dlgTip.SetToolTip($loraList,'Checked LoRAs are mixed into every render - small trained add-ons'+"`r`n"+'(face, style, pose). The ? button has the full manual.'+"`r`n"+('Files come from ' + $loraDirAbs))
        Add-AutoLabel $tabLora 'Strength (selected)' 344 32 | Out-Null
        $loraNum=New-Object System.Windows.Forms.NumericUpDown; $loraNum.Location=New-Object System.Drawing.Point(344,54); $loraNum.Size=New-Object System.Drawing.Size(90,23); $loraNum.Minimum=0; $loraNum.Maximum=1.5; $loraNum.Increment=0.05; $loraNum.DecimalPlaces=2; $loraNum.Value=1.0; $tabLora.Controls.Add($loraNum)
        # v0.3.46 (user): richer strength dial hint.
        $dlgTip.SetToolTip($loraNum,'Mixing dial for the highlighted LoRA: 1.0 full (start here),'+"`r`n"+'0.7-0.8 subtle, under 0.5 barely there, over 1.2 distorts.'+"`r`n"+'Saved per LoRA.')
        $loraNum.Add_ValueChanged({ $selS=Get-SgLoraStem ([string]$loraList.SelectedItem); if($selS){ $loraStrengths[$selS]=[double]$loraNum.Value } })
        $loraList.Add_SelectedIndexChanged({ $selS=Get-SgLoraStem ([string]$loraList.SelectedItem); if($selS -and $loraStrengths.Contains($selS)){ $loraNum.Value=[decimal]$loraStrengths[$selS] } })
        $loraRescan=Add-Button $tabLora 'Rescan folder' 344 88 100 27
        $loraRescan.Add_Click({
            # v0.3.45 (fix): a Rescan used to wipe all saved strengths, so one
            # accidental Rescan + Save silently cleared the user's LoRA setup.
            # Keep strengths for files that still exist; only drop removed ones.
            $loraSaved=@{}
            foreach($kS in @($loraStrengths.Keys)){ $loraSaved[$kS]=$loraStrengths[$kS] }
            $loraList.Items.Clear(); $loraStrengths.Clear()
            $any=$false
            $found=@(Get-SgLoraFiles)
            $brokenNow=@(Get-SgBrokenLoraStems)
            foreach($lf2 in $found){
                [void]$loraList.Items.Add((Get-SgLoraItemText ([string]$lf2.Stem) $brokenNow),$false); $any=$true
                if($loraSaved.Contains([string]$lf2.Stem)){ $loraStrengths[[string]$lf2.Stem]=$loraSaved[[string]$lf2.Stem] }
            }
            if(-not $any){ [void]$loraList.Items.Add('(no .safetensors files found)'); $loraList.Enabled=$false; $loraHint.Text=('No LoRA files found in: '+$loraDirAbs) } else { $loraList.Enabled=$true
                $loraHint.Text=('Found '+$found.Count+' LoRA file(s) in: '+$loraDirAbs + $(if($brokenNow.Count -gt 0){ "`r`n"+'Not loadable (will be skipped): '+($brokenNow -join ', ') } else { '' }))
                $loraHint.ForeColor=$(if($brokenNow.Count -gt 0){ $loraWarnColor } else { [System.Drawing.Color]::FromArgb(110,124,148) })
            }
        })
        # v0.3.10: optional LoRA downloader - opens a picker with the LoRAs
        # published for Sootglass (Comfy-Org/Hugging Face). Nothing is fetched until
        # the user ticks one and presses Download there.
        $loraGet=Add-Button $tabLora 'Get LoRAs...' 452 88 100 27
        $loraGet.Add_Click({
            $before=@(); foreach($lb in (Get-SgLoraFiles)){ $before += [string]$lb.Stem }
            Show-SgLoraDownloadDialog $g
            # A LoRA downloaded in the picker must be USABLE right away:
            # refresh the list, keep the existing checked state and check the
            # newly downloaded ones with the default strength 1.0 so the next
            # generation really uses them.
            $loraList.Items.Clear()
            $have=@()
            foreach($lf4 in (Get-SgLoraFiles)){ $have += [string]$lf4.Stem }
            $newOnes=@()
            foreach($hs in $have){ if($before -notcontains $hs){ $newOnes += $hs } }
            $brokenAfter=@(Get-SgBrokenLoraStems)
            foreach($hs in $have){
                $isNew=($newOnes -contains $hs)
                if($isNew -and -not $loraStrengths.Contains($hs)){ $loraStrengths[$hs]=1.0 }
                [void]$loraList.Items.Add((Get-SgLoraItemText $hs $brokenAfter), ($loraStrengths.Contains($hs)))
            }
            if($have.Count -gt 0){ $loraList.Enabled=$true } else { [void]$loraList.Items.Add('(no .safetensors files found)'); $loraList.Enabled=$false }
            if($newOnes.Count -gt 0){
                $loraHint.Text=('Downloaded and ready: '+($newOnes -join ', ')+"`r`nFolder: "+$loraDirAbs)
                foreach($hs in $newOnes){ for($li9=0;$li9 -lt $loraList.Items.Count;$li9++){ if((Get-SgLoraStem ([string]$loraList.Items[$li9])) -eq $hs){ $loraList.SetItemChecked($li9,$true); break } } }
            }
            if($brokenAfter.Count -gt 0){ $loraHint.Text=($loraHint.Text+"`r`n"+'Not loadable (will be skipped): '+($brokenAfter -join ', ')) }
        })
        $loraOpen=Add-Button $tabLora 'Open folder' 344 122 208 27
        $loraOpen.Add_Click({
            $openPath=Ensure-SgLoraDir
            if(-not $openPath){ $loraHint.Text='The LoRA folder could not be opened.'; return }
            try { Start-Process -FilePath $openPath -ErrorAction Stop } catch { $loraHint.Text=('Could not open LoRA folder: '+$_.Exception.Message) }
        })
        $dlgTip.SetToolTip($loraOpen,'Open the exact folder scanned for LoRA .safetensors files: '+$loraDirAbs)
        $loraHintText=('LoRA folder: '+$loraDirAbs+"`r`n"+'Copy .safetensors files here and press Rescan, or use Get LoRAs to download.')
        if($brokenLoraStems.Count -gt 0){ $loraHintText=$loraHintText+"`r`n"+('Not loadable (will be skipped): '+($brokenLoraStems -join ', ')) }
        $loraHint=New-Object System.Windows.Forms.Label; $loraHint.Text=$loraHintText; $loraHint.Location=New-Object System.Drawing.Point(12,212); $loraHint.Size=New-Object System.Drawing.Size(576,60); $loraHint.ForeColor=$(if($brokenLoraStems.Count -gt 0){ $loraWarnColor } else { [System.Drawing.Color]::FromArgb(110,124,148) }); $tabLora.Controls.Add($loraHint)
        if(-not $loraStems){ [void]$loraList.Items.Add('(no .safetensors files found)'); $loraList.Enabled=$false }
        # ---------------- TAB 3: speed & memory ------------------------------
        # v0.3.6: engine speed/memory features (sd-cli 3b12781+). Each one adds
        # exactly one optional engine flag when enabled, so a rollback is just
        # unticking the box.
        Add-AutoLabel $tabSpeed 'Speed & memory (engine options)' 12 8 | Out-Null
        $sageCheck=Add-Check $tabSpeed 'SageAttention - faster attention on NVIDIA GPUs' 12 32 576
        $sageCheck.Checked = ([string]$script:Settings.SageAttention -eq '1')
        $autoFitCheck=Add-Check $tabSpeed 'Auto-fit components to available memory' 12 62 576
        $autoFitCheck.Checked = ([string]$script:Settings.AutoFit -eq '1')
        Add-WrapLabel $tabSpeed 'Auto-fit keeps components on the GPU when they fit and moves only what does not. Recommended; CPU offload is no longer used.' 12 88 576 38 | Out-Null
        Add-AutoLabel $tabSpeed 'Step cache' 12 134 | Out-Null
        $cacheCombo=New-Object System.Windows.Forms.ComboBox; $cacheCombo.DropDownStyle='DropDownList'; $cacheCombo.Location=New-Object System.Drawing.Point(12,154); $cacheCombo.Size=New-Object System.Drawing.Size(240,26); $cacheCombo.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $cacheCombo.ForeColor=$cText; foreach($ci in @('Off (full quality)','EasyCache (~1.3-1.6x faster, tiny quality loss)')){[void]$cacheCombo.Items.Add($ci)}; $cacheCombo.SelectedIndex= if([string]$script:Settings.CacheMode -eq 'easycache'){1}else{0}; $tabSpeed.Controls.Add($cacheCombo); Set-SgComboTheme $cacheCombo $tabSpeed
        $prevCheck=Add-Check $tabSpeed 'Live preview - show the image while it renders' 12 192 576
        $prevCheck.Checked = ([string]$script:Settings.LivePreview -eq '1')
        Add-AutoLabel $tabSpeed 'Preview decoder' 12 226 | Out-Null
        $pvCombo=New-Object System.Windows.Forms.ComboBox; $pvCombo.DropDownStyle='DropDownList'; $pvCombo.Location=New-Object System.Drawing.Point(12,246); $pvCombo.Size=New-Object System.Drawing.Size(240,26); $pvCombo.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $pvCombo.ForeColor=$cText; foreach($pv in @('proj (fast, default)','vae (exact, slower)','tae (needs taesd file)','Off (no live preview)')){[void]$pvCombo.Items.Add($pv)}; $pvCombo.SelectedIndex= switch([string]$script:Settings.PreviewMethod){'vae'{1}'tae'{2}'none'{3}default{0}}; $tabSpeed.Controls.Add($pvCombo); Set-SgComboTheme $pvCombo $tabSpeed; $dlgTip.SetToolTip($pvCombo,'Preview decoder: proj = fast, vae = exact colors but slower,'+"`r`n"+'tae = needs a taesd file in models. Off = no preview.')
        Add-AutoLabel $tabSpeed 'Write a preview every' 12 280 | Out-Null
        $pvNum=New-Object System.Windows.Forms.NumericUpDown; $pvNum.Location=New-Object System.Drawing.Point(12,300); $pvNum.Size=New-Object System.Drawing.Size(70,23); $pvNum.Minimum=1; $pvNum.Maximum=20; $pvPv=0; if([int]::TryParse([string]$script:Settings.PreviewInterval,[ref]$pvPv)){ $pvNum.Value=[Math]::Max(1,[Math]::Min(20,$pvPv)) }else{ $pvNum.Value=4 }; $tabSpeed.Controls.Add($pvNum); $dlgTip.SetToolTip($pvNum,'Write a preview every N denoiser steps. 1 = smoothest but costs'+"`r`n"+'a little speed; 4 is a good middle ground.')
        Add-AutoLabel $tabSpeed 'steps (1-20)' 88 300 | Out-Null
        Add-WrapLabel $tabSpeed 'These only change HOW the engine runs, never what the prompt asks for. Step cache and SageAttention can slightly change fine detail - benchmark before/after in Benchmarks.' 12 336 576 44 | Out-Null
        $dlgTip.SetToolTip($sageCheck,'Engine flag --sage-attn (NVIDIA CUDA only).')
        $dlgTip.SetToolTip($autoFitCheck,'Keeps the selected backend and moves only model components that do not fit into available memory.')
        # ---------------- TAB 4: advanced tuning -----------------------------
        # v0.3.7 Advanced tuning - experiments for the user who likes tuning.
        # Everything here is optional: blank text or 'Default' means the flag
        # is omitted and the engine keeps its own choice.
        Add-AutoLabel $tabTune 'Advanced tuning (experimental)' 12 8 | Out-Null
        Add-AutoLabel $tabTune 'Distilled guidance' 12 38 | Out-Null
        $guidBox=Add-TextBox $tabTune ([string]$script:Settings.Guidance) 140 34 90 23; $dlgTip.SetToolTip($guidBox,'Distilled guidance scale (engine default 3.5). Blank = engine default.'+"`r`n"+'Only affects models with a guidance input.')
        Add-AutoLabel $tabTune 'Tileable output' 12 70 | Out-Null
        $tuneCircular=New-Object System.Windows.Forms.ComboBox; $tuneCircular.DropDownStyle='DropDownList'; $tuneCircular.Location=New-Object System.Drawing.Point(140,66); $tuneCircular.Size=New-Object System.Drawing.Size(240,26); $tuneCircular.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $tuneCircular.ForeColor=$cText; foreach($ti in @('Off (normal edges)','Both axes (seamless)','Width only','Height only')){[void]$tuneCircular.Items.Add($ti)}; $tuneCircular.SelectedIndex= switch([string]$script:Settings.Circular){'xy'{1}'x'{2}'y'{3}default{0}}; $tabTune.Controls.Add($tuneCircular); Set-SgComboTheme $tuneCircular $tabTune; $dlgTip.SetToolTip($tuneCircular,'Circular padding for tileable textures (e.g. for tiling backdrops).')
        Add-AutoLabel $tabTune 'Sampler RNG' 12 102 | Out-Null
        $tuneRng=New-Object System.Windows.Forms.ComboBox; $tuneRng.DropDownStyle='DropDownList'; $tuneRng.Location=New-Object System.Drawing.Point(140,98); $tuneRng.Size=New-Object System.Drawing.Size(240,26); $tuneRng.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $tuneRng.ForeColor=$cText; foreach($ti in @('Default (cuda)','std_default','cuda','cpu')){[void]$tuneRng.Items.Add($ti)}; $tuneRng.SelectedIndex= switch([string]$script:Settings.SamplerRng){'std_default'{1}'cuda'{2}'cpu'{3}default{0}}; $tabTune.Controls.Add($tuneRng); Set-SgComboTheme $tuneRng $tabTune; $dlgTip.SetToolTip($tuneRng,'Noise generator used by the sampler. Changing it makes seeds non-reproducible against old images.')
        Add-AutoLabel $tabTune 'Max VRAM (GiB)' 12 134 | Out-Null
        $vramBox=Add-TextBox $tabTune ([string]$script:Settings.MaxVram) 140 130 90 23; $dlgTip.SetToolTip($vramBox,'Per-device VRAM budget in GiB for automatic graph cutting, e.g. 6.'+"`r`n"+'Blank = engine decides. 0 = use live free VRAM.')
        $eagerCheck=Add-Check $tabTune 'Eager load - load all model weights at start' 12 166 576
        $eagerCheck.Checked = ([string]$script:Settings.EagerLoad -eq '1')
        $prefCheck=Add-Check $tabTune 'Disable weight prefetch (troubleshooting)' 12 196 576
        $prefCheck.Checked = ([string]$script:Settings.DisablePrefetch -eq '1')
        Add-WrapLabel $tabTune 'These are experiments: benchmark before/after in Benchmarks to see what each change is worth on this computer. Invalid numbers are ignored (the flag is simply omitted).' 12 226 576 44 | Out-Null
        $dlgTip.SetToolTip($eagerCheck,'Engine flag --eager-load: faster first image, slower start.')
        $dlgTip.SetToolTip($prefCheck,'Engine flag --disable-prefetch.')
        # ---------------- buttons --------------------------------------------
        $negOk=Add-Button $g 'Save' 424 518 96 32
        $negOk.AccessibleName='Save generation options'; $negOk.TabIndex=1
        $negCancel=Add-Button $g 'Cancel' 528 518 96 32
        # v0.3.46 tooltip audit: the speed/LoRA-tab controls and Save button.
        $dlgTip.SetToolTip($cacheCombo,'EasyCache reuses diffusion steps for the unchanged part:'+"`r`n"+'~1.3-1.6x faster, tiny quality loss. Off = full quality.')
        $dlgTip.SetToolTip($loraRescan,'Re-read the LoRA folder and refresh the list (keeps saved strengths).')
        # v0.3.46 (user): Get LoRAs now points to the manual too.
        $dlgTip.SetToolTip($loraGet,'Open the download dialog: official optional LoRA files from Hugging Face,'+"`r`n"+'one click to download. See the ? button for what a LoRA actually is.')
        $dlgTip.SetToolTip($negOk,'Save these generation options.')
        $negCancel.AccessibleName='Cancel without saving generation options'; $negCancel.TabIndex=2
        $negOk.Add_Click({
            $script:Settings.NegativePrompt=($box.Text -replace "(\r?\n)+",' ').Trim()
            $saveSampler=[string]$optSampler.SelectedItem; if($saveSampler -eq 'Default (euler)'){$saveSampler='Default (model)'}
            $saveSched=[string]$optSched.SelectedItem; if($saveSched -eq 'Default (Euler/discrete, shift 5)'){$saveSched='Default (model)'}
            $script:Settings.SamplingMethod=$saveSampler
            $script:Settings.Scheduler=$saveSched
            $script:Settings.ShowEngineCommandLine= if($cmdCheck.Checked){'1'}else{'0'}
            $script:Settings.SafeMode=[bool]$safeCheck.Checked
            $script:Settings.SageAttention= if($sageCheck.Checked){'1'}else{'0'}
            $script:Settings.AutoFit= if($autoFitCheck.Checked){'1'}else{'0'}
            $script:Settings.CacheMode= if($cacheCombo.SelectedIndex -eq 1){'easycache'}else{'Off'}
            $script:Settings.LivePreview= if($prevCheck.Checked){'1'}else{'0'}
            $script:Settings.PreviewMethod= switch($pvCombo.SelectedIndex){1{'vae'}2{'tae'}3{'none'}default{'proj'}}
            $script:Settings.PreviewInterval= [string]$pvNum.Value
            $loraSelParts=@()
            for($li2=0;$li2 -lt $loraList.Items.Count;$li2++){
                if($loraList.GetItemChecked($li2)){
                    $liS2=Get-SgLoraStem ([string]$loraList.Items[$li2])
                    if($loraStrengths.Contains($liS2)){ $loraSelParts += ($liS2 + ':' + [string]$loraStrengths[$liS2].ToString([System.Globalization.CultureInfo]::InvariantCulture)) }else{ $loraSelParts += ($liS2 + ':1') }
                }
            }
            $script:Settings.LoraSelection=($loraSelParts -join '|')
            $gi=0.0
            if([double]::TryParse(([string]$guidBox.Text).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$gi) -and -not [double]::IsNaN($gi) -and -not [double]::IsInfinity($gi)){ $script:Settings.Guidance=(ConvertFrom-SgDouble $gi) }else{ $script:Settings.Guidance='' }
            $script:Settings.Circular= switch($tuneCircular.SelectedIndex){1{'xy'}2{'x'}3{'y'}default{'off'}}
            $script:Settings.SamplerRng= switch($tuneRng.SelectedIndex){1{'std_default'}2{'cuda'}3{'cpu'}default{''}}
            $vi=0.0
            if([double]::TryParse(([string]$vramBox.Text).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$vi) -and $vi -ge 0 -and -not [double]::IsInfinity($vi) -and -not [double]::IsNaN($vi)){ $script:Settings.MaxVram=(ConvertFrom-SgDouble $vi) }else{ $script:Settings.MaxVram='' }
            $script:Settings.EagerLoad= if($eagerCheck.Checked){'1'}else{'0'}
            $script:Settings.DisablePrefetch= if($prefCheck.Checked){'1'}else{'0'}
            # PERSIST IMMEDIATELY (v0.1.89): Options changes used to be written
            # to disk only at the NEXT generate - deleting the negative prompt
            # and restarting Sootglass brought the old text back (user report), and
            # a Safe-mode toggle would silently revert the same way.
            [void](Save-Settings)
            $negState.Text=if($script:Settings.NegativePrompt){('Negative prompt: set ('+$script:Settings.NegativePrompt.Length+' chars)')}else{'Negative prompt: not set'}
            $g.Close()
        })
        $negCancel.Add_Click({$g.Close()})
        # v0.3.11: never open taller than the screen - on a small/laptop
        # display the old 1136 px dialog simply did not fit. The tab pages
        # scroll, so a shorter window still shows every control.
        try {
            $wa=[System.Windows.Forms.Screen]::FromControl($g).WorkingArea
            $maxClientH=$wa.Height-90
            if($g.ClientSize.Height -gt $maxClientH){
                $g.ClientSize=New-Object System.Drawing.Size(640,[Math]::Max(320,$maxClientH))
                $tabs.Height=[Math]::Max(200,$g.ClientSize.Height-64)
                $negOk.Location=New-Object System.Drawing.Point(424,($g.ClientSize.Height-42))
                $negCancel.Location=New-Object System.Drawing.Point(528,($g.ClientSize.Height-42))
            }
        } catch {}
    Enable-SgKeyToggle $g 0x4C  # v0.3.57: same key closes the window
        try { [void]$g.ShowDialog($f) } finally { try { $g.Dispose() } catch {} }
    }
    # 'Generation...' (v0.1.97): was 'Options...' - the header now has its
    # own Options menu (Setup / engine / Sootglass updates), so the in-panel
    # generation-settings button is named for what it opens. Width measured.
    $negBtn=Add-Button $left 'Generation...' 18 134 90 27
    $negBtn.Add_Click({ Show-SgGenerationOptionsDialog })
    $enabledOptionsBtn=Add-Button $left 'Active options...' 114 134 110 27
    $enabledOptionsBtn.Add_Click({
        $activeOptions=Get-SgEnabledOptionsSummary
        [System.Windows.Forms.MessageBox]::Show($f,$activeOptions,'Enabled options',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
    })
    # v0.3.46 (user, old bug: 'the white outline on pull down box, the
    # description above is just stealing that line'): at 175% DPI the
    # AutoSize captions closed right up onto the combo/textbox top edge
    # and covered the outline. Every caption below the prompt gained 3px
    # of clearance (rows unchanged otherwise).
    $styleLabel=Add-Label $left 'Visual style' 18 160 130
    # Snug dropdown (v0.1.97): fits 'Dark fantasy / gothic', barely.
    $style=New-Object System.Windows.Forms.ComboBox; $style.DropDownStyle='DropDownList'; $style.Location=New-Object System.Drawing.Point(18,181); $style.Size=New-Object System.Drawing.Size(160,23); $style.MaxDropDownItems=7; $style.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $style.ForeColor=$cText; foreach($item in @('None (no style)','Photorealistic','Anime','Digital illustration','Oil painting','Watercolor','3D render','Comic book','Cinematic','Fantasy art','Dark fantasy / gothic','Cyberpunk / sci-fi','Studio portrait','Sketch / pencil drawing','Pixel art','Synthwave / retro 80s','Low poly 3D')){[void]$style.Items.Add($item)}; $style.SelectedItem=[string]$script:Settings.ImageStyle; if($style.SelectedIndex -lt 0){$style.SelectedIndex=0}; $left.Controls.Add($style); Set-SgComboTheme $style $left
    # Resolution sits UNDER Visual style (v0.1.99, user).
    # v0.3.46 (user: 'resolution steal a line + steps + cfg scale +
    # images + seed + render speed'): caption AutoSize height is 21px, so
    # a caption at control_y-20 reached 1px INTO the control - and a
    # label's simulated transparency paints the panel background over a
    # SIBLING control's border row. Transparency cannot fix overlap;
    # only clearance can. All caption rows moved up 2px so the caption
    # box ends 1px above the control below (and 1px below the control
    # above).
    $resLabel=Add-Label $left 'Resolution' 18 204 90
    # Snug dropdown (v0.1.97): fits 'Landscape 16:9  |  1360 x 768', barely.
    $res=New-Object System.Windows.Forms.ComboBox; $res.DropDownStyle='DropDownList'; $res.Location=New-Object System.Drawing.Point(18,226); $res.Size=New-Object System.Drawing.Size(190,23); $res.MaxDropDownItems=7; $res.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $res.ForeColor=$cText
    $resItems=@('Landscape 16:9  |  1360 x 768','Square  |  1024 x 1024','Portrait 3:4  |  768 x 1024','Landscape 4:3  |  1280 x 960','Portrait 9:16  |  768 x 1360','2K Landscape  |  2560 x 1440','2K Square  |  2048 x 2048','2K Portrait  |  1536 x 2048','2K 4:3  |  2048 x 1536','2K 9:16  |  1440 x 2560','4K Landscape  |  3840 x 2160','4K Square  |  4096 x 4096','4K Portrait  |  3072 x 4096','4K 4:3  |  4096 x 3072','4K 9:16  |  2160 x 3840','Custom dimensions')
    foreach($ri in $resItems){[void]$res.Items.Add($ri)}; $left.Controls.Add($res); Set-SgComboTheme $res $left
    $wBox=Add-TextBox $left ([string]$script:Settings.Width) 232 226 82 23; $hBox=Add-TextBox $left ([string]$script:Settings.Height) 327 226 82 23
    $widthLabel=Add-Label $left 'Width' 232 204 80; $heightLabel=Add-Label $left 'Height' 327 204 80
    $resMap=@(@(1360,768),@(1024,1024),@(768,1024),@(1280,960),@(768,1360),@(2560,1440),@(2048,2048),@(1536,2048),@(2048,1536),@(1440,2560),@(3840,2160),@(4096,4096),@(3072,4096),@(4096,3072),@(2160,3840))
    $matched=-1; for($ri=0;$ri -lt $resMap.Count;$ri++){if([int]$script:Settings.Width -eq $resMap[$ri][0] -and [int]$script:Settings.Height -eq $resMap[$ri][1]){$matched=$ri;break}}; if($matched -ge 0){$res.SelectedIndex=$matched}else{$res.SelectedIndex=15}
    $res.Add_SelectedIndexChanged({ if($res.SelectedIndex -ge 0 -and $res.SelectedIndex -lt $resMap.Count){$wBox.Text=[string]$resMap[$res.SelectedIndex][0];$hBox.Text=[string]$resMap[$res.SelectedIndex][1]} })
    $stepsLabel=Add-Label $left 'Steps' 18 249 70; $steps=Add-TextBox $left ([string]$script:Settings.Steps) 18 271 75 26
    $cfgLabel=Add-Label $left 'CFG scale' 110 249 90; $cfg=Add-TextBox $left ([string]$script:Settings.CfgScale) 110 271 62 26
    $cfgHelp=Add-Button $left '?' 174 271 20 27
    $cfgHelp.AccessibleName='Explain CFG scale'
    $cfgHelp.Add_Click({
        [System.Windows.Forms.MessageBox]::Show("CFG scale (Classifier-Free Guidance) controls how strictly the image follows your prompt.`r`n`r`n- Low (1-4): more artistic freedom, softer prompt adherence. This model is tuned for this range - the default 3 suits it well.`r`n- Medium (5-10): stronger prompt following; colors and contrast grow.`r`n- High (15-30): forces the prompt hard - often causes burned, oversaturated or distorted images.`r`n`r`nRule of thumb: raise it only if the image ignores parts of your prompt; lower it if images look overcooked.",'What is CFG scale?',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
    })
    # v0.3.46 (user: 'why not erase that box, redo the box?'): the Images box
    # was the ONLY editable combo (DropDown) - its system edit frame leaked
    # white slivers above and under the dropdown arrow that no theming could
    # kill. Rebuilt as a DropDownList like every other combo: owner-drawn
    # dark, pixel-clean. Custom counts still work - a stored value that is
    # not in the list is simply added as an item.
    $countLabel=Add-Label $left 'Images' 202 249 70
    $count=New-Object System.Windows.Forms.ComboBox; $count.DropDownStyle='DropDownList'; $count.Location=New-Object System.Drawing.Point(202,271); $count.Size=New-Object System.Drawing.Size(75,26); foreach($n in @(1,2,4,8,16,32,64,128,256,512,1000)){[void]$count.Items.Add([string]$n)}
    $storedCount=[string]$script:Settings.ImageCount
    if(-not $count.Items.Contains($storedCount) -and $storedCount -match '^\d+$'){[void]$count.Items.Add($storedCount)}
    try { $count.SelectedItem=$storedCount } catch {}
    if($count.SelectedIndex -lt 0){$count.SelectedIndex=0}
    $left.Controls.Add($count); Set-SgComboTheme $count $left
    $seedLabel=Add-Label $left 'Seed (-1 = random)' 284 249 116; $seed=Add-TextBox $left ([string]$script:Settings.Seed) 284 271 90 26
    # Speed modes (v0.1.93): 8x and Fastest REMOVED from the UI - measured,
    # their drafts (35% / 128-px side) are too soft to be useful. The engine
    # and all internal helpers still SUPPORT '8x'/'Fast' for old benchmark
    # data and old settings.
    # v0.3.11: the speed dropdown had NO caption at all (the user saw a
    # combo box with nothing above it) - it now has one.
    $speedLabel=Add-Label $left 'Render speed' 18 294 100
    $speedCombo=New-Object System.Windows.Forms.ComboBox; $speedCombo.DropDownStyle='DropDownList'; $speedCombo.Location=New-Object System.Drawing.Point(18,318); $speedCombo.Size=New-Object System.Drawing.Size(220,23); $speedCombo.MaxDropDownItems=3; $speedCombo.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $speedCombo.ForeColor=$cText; foreach($si in @('Exact (full quality)','~2x faster (70%)','~4x faster (50%)')){[void]$speedCombo.Items.Add($si)}; $speedCombo.SelectedIndex=0; $left.Controls.Add($speedCombo); Set-SgComboTheme $speedCombo $left
    $speedHint=New-Object System.Windows.Forms.Label; $speedHint.Text='Faster modes make smaller drafts, then enlarge.'; $speedHint.Location=New-Object System.Drawing.Point(252,314); $speedHint.Size=New-Object System.Drawing.Size(282,32); $speedHint.ForeColor=[System.Drawing.Color]::FromArgb(110,124,148); $speedHint.TextAlign='MiddleLeft'; $left.Controls.Add($speedHint)
    # v0.3.46: LAYOUT - compose background + subject placement at exact pixel
    # coordinates; the composite becomes the img2img init image. The engine
    # repaints it (init strength), so the layout steers composition while the
    # model supplies detail. State lives in $script:SgLayoutInit. The two
    # buttons share the ACTION ROW (Update-SgLeftActionLayout) so they flow
    # with the window like Generate/Cancel do - a static row collided with
    # the status line at runtime (user report: text/button overlap).
    # v0.3.46 (user: 'layout button and X has bright outline, not exactly
    # uniform'): these two were the only main-window buttons still in
    # WinForms Standard style - the raised 3D border paints a bright
    # top-left edge, and the x had no BackColor at all (default light
    # gray). Flattened to the same borderless style as Generate; colors
    # are (re)applied by Update-SgLayoutLabel.
    $layoutBtn=New-Object System.Windows.Forms.Button; $layoutBtn.Text='Layout: none'; $layoutBtn.Location=New-Object System.Drawing.Point(404,356); $layoutBtn.Size=New-Object System.Drawing.Size(112,27); $layoutBtn.FlatStyle='Flat'; $layoutBtn.FlatAppearance.BorderSize=0; $left.Controls.Add($layoutBtn)
    $layoutClear=New-Object System.Windows.Forms.Button; $layoutClear.Text='x'; $layoutClear.Location=New-Object System.Drawing.Point(522,356); $layoutClear.Size=New-Object System.Drawing.Size(24,27); $layoutClear.FlatStyle='Flat'; $layoutClear.FlatAppearance.BorderSize=0; $layoutClear.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $layoutClear.ForeColor=$cText; $left.Controls.Add($layoutClear)
    function Update-SgLayoutLabel {
        if($script:SgLayoutInit -and $script:SgLayoutInit.Path){
            # v0.3.46 INPAINT: express the armed MODE (Qwen audit finding 12 -
            # four engine behaviours collapsed into two captions).
            $layoutBtn.Text=$(switch([string]$script:SgLayoutInit.MaskMode){
                'subject' {'Layout: inpaint'}
                'background' {'Layout: scene fill'}
                'direct' {'Layout: direct'}
                'painted' {'Layout: paint'}
                'reference' {'Layout: ref'}
                default {'Layout: ON'}
            })
            $layoutBtn.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $layoutBtn.ForeColor=[System.Drawing.Color]::White
        } else {
            $layoutBtn.Text='Layout: none'
            $layoutBtn.BackColor=[System.Drawing.Color]::FromArgb(39,51,69); $layoutBtn.ForeColor=$cText
        }
        try {
            $tipText=if($script:SgLayoutInit -and $script:SgLayoutInit.Path){
                if([string]$script:SgLayoutInit.MaskMode -eq 'reference'){
                    'Active reference edit: '+[string]$script:SgLayoutInit.Path+"`r`n"+'The prompt describes the change; face, identity and framing are kept.'+"`r`n"+'No init strength or mask is used. Full-size references are slower.'
                } else {
                    'Active layout: '+[string]$script:SgLayoutInit.Path+"`r`n"+('mode '+[string]$script:SgLayoutInit.MaskMode+', strength '+[string]$script:SgLayoutInit.Strength)
                }
            } else {
                'Compose the picture before rendering: background + subject the engine'+"`r`n"+'repaints. Full manual: the ? button in the editor.'
            }
            $tip.SetToolTip($layoutBtn,$tipText)
        } catch {}
        # v0.3.46: 'Layout: inpaint' needs more width than 'Layout: none' -
        # auto-fit, then re-flow the action row so nothing overlaps. The row
        # Y must follow the CURRENT prompt growth (PromptExtra would
        # otherwise default to 0 and yank the row up onto the settings rows
        # - user report: 'all buttons are very bad laid' after the editor).
        try { Set-SgButtonText $layoutBtn $layoutBtn.Text; Update-SgLeftActionLayout ([Math]::Max(-999,([int]$prompt.Height - 96))) } catch {}
    }
    $layoutBtn.Add_Click({ Show-SgLayoutEditor $f $fileList })
    $layoutClear.Add_Click({
        $script:SgLayoutInit=$null
        Update-SgLayoutLabel
    })
    Update-SgLayoutLabel
    # OUTPUT FOLDER (v0.1.98): MOVED INTO THE HEADER OPTIONS MENU (user).
    # The read-only textbox stays as a HIDDEN state holder - the generate
    # handler and 'Open output' read it directly.
    $out=Add-TextBox $left ([string]$script:Settings.OutputPath) 0 0 506 23; $out.ReadOnly=$true; $out.Visible=$false
    # Model files (v0.1.98): MOVED INTO THE HEADER OPTIONS MENU (user). The
    # four path textboxes remain as HIDDEN state holders - the generate
    # handler reads them directly. 'Model files...' opens a dialog that
    # edits copies of them (OK applies, Cancel discards).
    $modelRows=@(
      @('Diffusion model','DiffusionModelPath','moss_image_sft_int8_convrot.safetensors'),
      @('LLM','LlmPath','Qwen3.5-9B-Q4_K_M.gguf'),
      @('VAE','VaePath','flux2-vae.safetensors'),
      @('Tokenizer','TokenizerPath','tokenizer_qwen3.5.json')
    )
    $modelControls=@{}
    foreach($mr in $modelRows){
        $val=[string]$script:Settings[$mr[1]]; if([string]::IsNullOrWhiteSpace($val)){$val=Join-Path $script:AppRoot ('models\'+$mr[2])} else {$val=Get-AbsoluteAppPath $val}
        $tb=Add-TextBox $left $val 0 0 419 23; $tb.Visible=$false
        $modelControls[$mr[1]]=$tb
    }
    function Update-SgModelSummary {
        $check=@((Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)))
        foreach($k in @('DiffusionModelPath','LlmPath','VaePath','TokenizerPath')){ $check+=(Get-AbsoluteAppPath $modelControls[$k].Text) }
        return @($check | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count
    }
    function Show-SgModelFilesDialog {
        $g=New-Object System.Windows.Forms.Form
        $g.Text='Model files'; $g.ClientSize=New-Object System.Drawing.Size(600,296); $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false; $g.MinimizeBox=$false; $g.ShowInTaskbar=$false
        $g.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
        $hint=New-Object System.Windows.Forms.Label; $hint.Text='The engine and model files Sootglass loads. Paths are resolved against the Sootglass folder.'; $hint.Location=New-Object System.Drawing.Point(12,10); $hint.Size=New-Object System.Drawing.Size(576,20); $hint.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($hint)
        $dlgBoxes=@{}
        # v0.3.1: the summary label is created BEFORE the browse-button loop:
        # GetNewClosure() captures the variables that exist at closure-creation
        # time, so a label defined after the loop arrives as \$null inside the
        # click handler.
        $dlgSummary=New-Object System.Windows.Forms.Label; $dlgSummary.Location=New-Object System.Drawing.Point(12,194); $dlgSummary.Size=New-Object System.Drawing.Size(576,20); $g.Controls.Add($dlgSummary)
        $y=38
        # ENGINE ROW (v0.2.6): the health count is 'N of 5 engine/model files'
        # - the engine file is the fifth file, but the dialog only showed the
        # four model rows, so the number never matched what was visible.
        # The engine path is read-only here (it is edited in Hardware /
        # Setup), it just makes the fifth counted file visible.
        $engL=New-Object System.Windows.Forms.Label; $engL.Text='Engine'; $engL.Location=New-Object System.Drawing.Point(12,($y+3)); $engL.Size=New-Object System.Drawing.Size(120,22); $engL.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($engL)
        $engTb=New-Object System.Windows.Forms.TextBox; $engTb.AccessibleName='Engine file path (read only)'; $engTb.TabStop=$false; $engTb.Text=[string]$script:Settings.EnginePath; $engTb.Location=New-Object System.Drawing.Point(140,$y); $engTb.Size=New-Object System.Drawing.Size(364,23); $engTb.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $engTb.ForeColor=$cText; $engTb.BorderStyle='FixedSingle'; $engTb.ReadOnly=$true; $g.Controls.Add($engTb)
        $engTb.ForeColor= if (Test-Path -LiteralPath (Get-AbsoluteAppPath $engTb.Text) -PathType Leaf) { [System.Drawing.Color]::FromArgb(230,236,245) } else { [System.Drawing.Color]::FromArgb(224,138,138) }
        $y+=30
        foreach($mr in $modelRows){
            $rl=New-Object System.Windows.Forms.Label; $rl.Text=$mr[0]; $rl.Location=New-Object System.Drawing.Point(12,($y+3)); $rl.Size=New-Object System.Drawing.Size(120,22); $rl.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($rl)
            $tb=New-Object System.Windows.Forms.TextBox; $tb.AccessibleName=([string]$mr[0]+' file path'); $tb.TabIndex=($dlgBoxes.Count); $tb.Text=[string]$modelControls[$mr[1]].Text; $tb.Location=New-Object System.Drawing.Point(140,$y); $tb.Size=New-Object System.Drawing.Size(354,23); $tb.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $tb.ForeColor=$cText; $tb.BorderStyle='FixedSingle'; $g.Controls.Add($tb)
            $dlgBoxes[$mr[1]]=$tb
            $bb=Add-Button $g 'Browse...' 502 $y 86 27
            $bb.AccessibleName=('Browse for '+[string]$mr[0]+' file'); $bb.TabIndex=($dlgBoxes.Count+3)
            $key=$mr[1]
            $bb.Add_Click({$dlg=New-Object System.Windows.Forms.OpenFileDialog;$dlg.Title="Select file";$dlg.Filter='Model and data files|*.safetensors;*.gguf;*.json|All files (*.*)|*.*';$dlg.CheckFileExists=$true;$cur=Get-AbsoluteAppPath $dlgBoxes[$key].Text;if(Test-Path -LiteralPath $cur -PathType Leaf){$dlg.InitialDirectory=Split-Path -Parent $cur;$dlg.FileName=Split-Path -Leaf $cur}else{$modelsDir=Join-Path $script:AppRoot 'models';if(Test-Path -LiteralPath $modelsDir -PathType Container){$dlg.InitialDirectory=$modelsDir}};if($dlg.ShowDialog($g) -eq 'OK'){$dlgBoxes[$key].Text=$dlg.FileName};[void](Update-SgDlgSummaryBoxes $dlgBoxes $dlgSummary);$dlg.Dispose()}.GetNewClosure())
            $y+=30
        }
        # v0.3.1: the updater is SCRIPT-scoped (with explicit parameters). The old
        # nested function could not be called from the browse-button closure
        # built with GetNewClosure() - cancelling the file picker threw
        # "The term 'Update-SgDlgSummary' is not recognized" as an unhandled
        # exception dialog.
        Update-SgDlgSummaryBoxes $dlgBoxes $dlgSummary
        $ok=Add-Button $g 'OK' 412 226 76 30
        $ok.AccessibleName='Apply model file paths'; $ok.TabIndex=8
        $cancel=Add-Button $g 'Cancel' 496 226 76 30
        $cancel.AccessibleName='Cancel without applying model file paths'; $cancel.TabIndex=9
        $ok.Add_Click({
            foreach($k in @('DiffusionModelPath','LlmPath','VaePath','TokenizerPath')){ $modelControls[$k].Text=[string]$dlgBoxes[$k].Text }
            $g.Close()
        })
        $cancel.Add_Click({$g.Close()})
        $g.AcceptButton=$ok
        $g.CancelButton=$cancel
    Enable-SgKeyToggle $g 0x4D  # v0.3.57: same key closes the window
        try { [void]$g.ShowDialog($f) } finally { try { $g.Dispose() } catch {} }
    }

    # Compact action row (v0.1.96/98): half-size buttons (24 px tall). The
    # row is placed by Update-SgLeftActionLayout right below the speed
    # hint; with Output folder / Model files / Error report / Benchmarks in
    # the header Options menu, only the four generation actions remain.
    try { $f.Refresh() } catch {}
    # v0.3.57: '&' gives the button a mnemonic (Alt+G) - paired with the
    # Ctrl keys wired further down.
    $generate=Add-Button $left '&Generate' 18 356 96 27; $generate.BackColor=$cAccent; $generate.ForeColor=[System.Drawing.Color]::White; $generate.Font=New-Object System.Drawing.Font('Segoe UI Semibold',9,[System.Drawing.FontStyle]::Bold)
    $cancel=Add-Button $left '&Cancel' 120 348 60 27; $cancel.Enabled=$false
    # Pause/Resume (v0.1.91): freezes the RUNNING engine process for real
    # (ntdll NtSuspendProcess) and continues it on Resume - a large batch
    # can be put on hold without losing the run.
    $btnPause=Add-Button $left '&Pause' 186 348 60 27; $btnPause.Enabled=$false
    $btnPause.Add_Click({
        $st=$script:GenState
        if (-not $st.IsRunning -or $null -eq $st.Process -or $st.Process.HasExited) { return }
        if (-not $st.Paused) {
            if (Suspend-SgProcess $st.Process) {
                $st.Paused=$true; $st.PausedAt=Get-Date
                $btnPause.Text='&Resume'
                $status.Text=("PAUSED - image {0} of {1} frozen (VRAM stays allocated). Click Resume to continue." -f [int]$st.CurrentImageIndex,[int]$st.Job.Count)
                $log.AppendText("`r`nPaused: the engine process is frozen mid-batch. Images already saved are kept; nothing renders until you click Resume.")
            } else {
                $log.AppendText("`r`nPause failed: the engine process could not be suspended (it keeps running).")
            }
        } else {
            if (Resume-SgProcess $st.Process) {
                # Shift the time anchors by the paused span so elapsed
                # times, the ETA and the power meter exclude the pause.
                $pauseSpan=((Get-Date)-$st.PausedAt).TotalSeconds
                if ($st.JobStartedAt) { $st.JobStartedAt=$st.JobStartedAt.AddSeconds($pauseSpan) }
                if ($st.ImageStartedAt) { $st.ImageStartedAt=$st.ImageStartedAt.AddSeconds($pauseSpan) }
                if ($script:BenchStartedAt) { $script:BenchStartedAt=$script:BenchStartedAt.AddSeconds($pauseSpan) }
                $st.PausedTotalSec=[double]$st.PausedTotalSec+$pauseSpan
                $st.Paused=$false; $st.PausedAt=$null
                $st.PowerLastSample=Get-Date
                $btnPause.Text='&Pause'
                $status.Text='Rendering...'
                $log.AppendText(("`r`nResumed after {0} paused. Rendering continues." -f (Format-SgDuration $pauseSpan)))
            } else {
                $log.AppendText("`r`nResume failed: the engine process could not be resumed.")
            }
        }
    })
    $openOut=Add-Button $left 'Open output' 308 348 92 27
    # v0.3.46 (user: 'transparent background - worth keeping in sg?'): the
    # engine cannot generate alpha, so this is the honest post-process: cut
    # the flat background of the SELECTED generated image and save a
    # <name>_alpha.png beside it. Sits in the action stack under Open output.
    $alphaCutBtn=Add-Button $left 'Cut background' 384 138 150 27
    $alphaCutBtn.Add_Click({
        if(-not $fileList.SelectedItem){
            [System.Windows.Forms.MessageBox]::Show($f,'Select a generated image in the list first - the cut works on the selected PNG.','Cut background',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
            return
        }
        $cutSrc=[string]$fileList.SelectedItem
        if(-not (Test-Path -LiteralPath $cutSrc -PathType Leaf)){
            [System.Windows.Forms.MessageBox]::Show($f,('That image is gone from disk:{0}{1}' -f "`r`n",$cutSrc),'Cut background',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        }
        $cutRes=$null
        try {
            $oldCur=[System.Windows.Forms.Cursor]::Current
            [System.Windows.Forms.Cursor]::Current=[System.Windows.Forms.Cursors]::WaitCursor
            $cutRes=New-SgAlphaCutCopy $cutSrc 32
            [System.Windows.Forms.Cursor]::Current=$oldCur
        } catch {
            try { [System.Windows.Forms.Cursor]::Current=$oldCur } catch {}
            $cutRes=[pscustomobject]@{ Ok=$false; Message=('Cut failed: '+$_.Exception.Message) }
        }
        if($cutRes.Ok){
            Update-SgFileList
            for($aci=0;$aci -lt $fileList.Items.Count;$aci++){ if([string]$fileList.Items[$aci] -eq $cutRes.OutPath){ $fileList.SelectedIndex=$aci; break } }
            $log.AppendText(("`r`nAlpha cut: {0} -> {1} ({2}% cut, border {3}% flat)" -f (Split-Path $cutSrc -Leaf),(Split-Path $cutRes.OutPath -Leaf),$cutRes.CutPercent,$cutRes.FlatPercent))
            $status.Text=('Background cut: '+(Split-Path $cutRes.OutPath -Leaf))
            [System.Windows.Forms.MessageBox]::Show($f,$cutRes.Message,'Background cut - done',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
        } else {
            $log.AppendText(("`r`nAlpha cut refused: {0}" -f ($cutRes.Message -replace "`r`n",' ')))
            $status.Text='Background cut: refused (see message)'
            [System.Windows.Forms.MessageBox]::Show($f,$cutRes.Message,'Background cut - not possible',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
        }
    })
    # Skip (v0.3.9): abandons the image currently being rendered and moves
    # on to the next one of the batch. Works because Sootglass runs ONE engine
    # process per image: every image is saved the moment it is done, so a
    # skipped image loses nothing that is already on disk.
    $btnSkip=Add-Button $left '&Skip' 252 348 50 27; $btnSkip.Enabled=$false
    $btnSkip.Add_Click({
        $st=$script:GenState
        if (-not $st.IsRunning -or $null -eq $st.Process -or $st.Process.HasExited) { return }
        $st.SkipRequested=$true
        $status.Text=("Skipping image {0} of {1}..." -f [int]$st.BatchIndex,[int]$st.Job.Count)
        $log.AppendText(("`r`nSkip requested: stopping the current image ({0} of {1}). Images already saved are kept." -f [int]$st.BatchIndex,[int]$st.Job.Count))
        try {
            $skipPid=$st.Process.Id
            $taskkill=Join-Path $env:WINDIR 'System32\taskkill.exe'
            Start-Process -FilePath $taskkill -ArgumentList @('/PID',[string]$skipPid,'/T','/F') -WindowStyle Hidden -Wait | Out-Null
        } catch { try { $st.Process.Kill() } catch {} }
    })
    # ---------------------------------------------------------------
    # v0.3.57: KEYBOARD SHORTCUTS
    # The Options menu used to be reachable only with the mouse. Every
    # entry now has a Ctrl key (shown on the right of the menu row), and
    # the four generation actions have their own keys. The mnemonics
    # ('&Generate') underline the letter that Alt+<letter> activates.
    # ---------------------------------------------------------------
    $script:SgShortcutHelp=@(
        @('Ctrl+O','Open the Options menu'),
        @('Ctrl+Enter  /  Ctrl+G','Generate the image(s)'),
        @('Esc  /  Ctrl+.','Cancel the running generation'),
        @('Ctrl+P / Space','Pause / resume the running render'),
        @('Ctrl+S','Skip the image being rendered'),
        @('Ctrl+Shift+O','Open the output folder'),
        @('Ctrl+M','Model files...'),
        @('Ctrl+L','LoRA models...'),
        @('Ctrl+Shift+P','Prompt history code...'),
        @('Ctrl+B','Benchmarks...'),
        @('Ctrl+E','Log & report window'),
        @('Ctrl+H','Hardware / Setup...'),
        @('Ctrl+U','Update engine...'),
        @('Ctrl+K','Switch models...'),
        @('Ctrl+T','Window texture...'),
        @('Ctrl+Shift+U','Update Sootglass...'),
        @('Ctrl+Shift+A','About Sootglass Studio...'),
        @('Ctrl+/','This shortcut list')
    )
    # v0.3.57 (user): ONE place for generation logs + the error report. The
    # left list shows every retained generation log (newest first, from
    # logs\run-*.txt); picking one shows the full engine stdout/stderr of
    # that run. The Copy report button still produces the full anonymised
    # diagnostic (settings + state + log tail), and Open logs shell-opens
    # the folder with both run-*.txt and error-report-*.txt files.
    function Show-SgLogReportDialog {
        $lr=New-Object System.Windows.Forms.Form
        $lr.Text='Generation log & error report'; $lr.Size=New-Object System.Drawing.Size(760,560)
        $lr.StartPosition='CenterParent'; $lr.FormBorderStyle='FixedDialog'; $lr.MaximizeBox=$false
        $lr.BackColor=$cPanel; $lr.ForeColor=$cText; $lr.Font=New-Object System.Drawing.Font('Segoe UI',9)
        $lrList=New-Object System.Windows.Forms.ListBox; $lrList.Size=New-Object System.Drawing.Size(250,470)
        $lrList.Location=New-Object System.Drawing.Point(12,38); $lrList.BackColor=$cText; $lrList.ForeColor=$cPanel
        $lrText=New-Object System.Windows.Forms.TextBox; $lrText.Multiline=$true; $lrText.ReadOnly=$true
        $lrText.ScrollBars='Both'; $lrText.WordWrap=$false
        try { $lrText.Font=New-Object System.Drawing.Font('Consolas',8.5) } catch {}
        $lrText.Size=New-Object System.Drawing.Size(470,470); $lrText.Location=New-Object System.Drawing.Point(270,38)
        $lrLbl=New-Object System.Windows.Forms.Label; $lrLbl.Text='Generation runs (newest first) - content on the right.'
        $lrLbl.AutoSize=$true; $lrLbl.Location=New-Object System.Drawing.Point(12,12)
        $lr.Controls.Add($lrLbl); $lr.Controls.Add($lrList); $lr.Controls.Add($lrText)
        $runFiles=@()
        try {
            $runFiles=@(Get-ChildItem (Join-Path $script:AppRoot 'logs') -Filter 'run-*.txt' -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 30)
        } catch {}
        foreach($rf in $runFiles){ [void]$lrList.Items.Add(($rf.LastWriteTime.ToString('yyyy-MM-dd HH:mm')+'  '+([math]::Round($rf.Length/1KB,1).ToString()+ ' KB'))) }
        if($runFiles.Count -eq 0){ [void]$lrList.Items.Add('(no generation logs yet)') }
        $lrSel={ try {
            if($lrList.SelectedIndex -ge 0 -and $lrList.SelectedIndex -lt $runFiles.Count){
                $f2=$runFiles[$lrList.SelectedIndex]
                $t2=[System.IO.File]::ReadAllText($f2.FullName)
                if($t2.Length -gt 300000){ $t2=('(truncated - full file: '+$f2.FullName+")`r`n"+$t2.Substring($t2.Length-300000)) }
                $lrText.Text=$t2
            } elseif($runFiles.Count -eq 0){ $lrText.Text='No generation logs yet. A log is written for EVERY generation (raw engine stdout/stderr) into logs\run-*.txt.' }
        } catch { $lrText.Text=('could not read: '+$_.Exception.Message) } }
        $lrList.Add_SelectedIndexChanged($lrSel)
        if($runFiles.Count -gt 0){ $lrList.SelectedIndex=0 }
        $lrCopy=New-Object System.Windows.Forms.Button; $lrCopy.Text='Copy error report'
        $lrCopy.Size=New-Object System.Drawing.Size(130,30); $lrCopy.Location=New-Object System.Drawing.Point(12,514)
        $lrCopy.FlatStyle='Flat'
        $lrCopy.Add_Click({ try { Copy-SgErrorReport } catch {} })
        $lrOpen=New-Object System.Windows.Forms.Button; $lrOpen.Text='Open logs folder'
        $lrOpen.Size=New-Object System.Drawing.Size(120,30); $lrOpen.Location=New-Object System.Drawing.Point(150,514)
        $lrOpen.FlatStyle='Flat'
        $lrOpen.Add_Click({
            try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+(Join-Path $script:AppRoot 'logs')+'"') } catch {}
        })
        $lrClose=New-Object System.Windows.Forms.Button; $lrClose.Text='Close'
        $lrClose.Size=New-Object System.Drawing.Size(90,30); $lrClose.Location=New-Object System.Drawing.Point(650,514)
        $lrClose.FlatStyle='Flat'
        $lrClose.Add_Click({ $lr.Close() })
        $lr.AcceptButton=$lrClose; $lr.CancelButton=$lrClose
        $lr.Controls.Add($lrCopy); $lr.Controls.Add($lrOpen); $lr.Controls.Add($lrClose)
    Enable-SgKeyToggle $lr 0x45  # v0.3.57: same key closes the window
        try { [void]$lr.ShowDialog($f) } finally { try { $lr.Dispose() } catch {} }
    }
    # v0.3.57 (user): pressing the SAME shortcut again while one of the
    # app's dialogs is open CLOSES it (open/close toggle). Enable-SgKeyToggle
    # wires KeyPreview + a KeyDown close into a dialog. The KeyValue match
    # deliberately uses plain VK codes; Shift combos (About 0x41 etc.) close
    # on the same VK regardless of shift - no conflict with other openers.
    function Enable-SgKeyToggle([System.Windows.Forms.Form]$dlg,[int]$vkKeyVal){
        if($null -eq $dlg){ return }
        try {
            $dlg.KeyPreview=$true
            $dlg.Add_KeyDown({
                param($sender,$e)
                if($e.KeyValue -eq $vkKeyVal){
                    try { $sender.Close() } catch {}
                    $e.SuppressKeyPress=$true; $e.Handled=$true
                }
            }.GetNewClosure())
        } catch {}
    }

    function Show-SgShortcutDialog {
        $gd=New-Object System.Windows.Forms.Form
        $gd.Text='Keyboard shortcuts'; $gd.ClientSize=New-Object System.Drawing.Size(444,362); $gd.StartPosition='CenterParent'; $gd.FormBorderStyle='FixedDialog'; $gd.MaximizeBox=$false; $gd.MinimizeBox=$false; $gd.ShowInTaskbar=$false
        $gd.BackColor=$cPanel; $gd.ForeColor=$cText; $gd.Font=New-Object System.Drawing.Font('Segoe UI',9)
                $gdLbl=New-Object System.Windows.Forms.Label; $gdLbl.Text='Sootglass shortcuts - press the key while the main window has focus.'; $gdLbl.Location=New-Object System.Drawing.Point(12,8); $gdLbl.Size=New-Object System.Drawing.Size(420,18); $gdLbl.ForeColor=$cMuted; $gd.Controls.Add($gdLbl)
                $gdList=New-Object System.Windows.Forms.ListBox; $gdList.Location=New-Object System.Drawing.Point(12,28); $gdList.Size=New-Object System.Drawing.Size(420,296); $gdList.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $gdList.ForeColor=$cText; $gdList.BorderStyle='None'; $gdList.IntegralHeight=$false; $gdList.Font=New-Object System.Drawing.Font('Consolas',9); $gd.Controls.Add($gdList)
        foreach($row in $script:SgShortcutHelp){ [void]$gdList.Items.Add(($row[0].PadRight(26)+'  '+$row[1])) }
                $gdOk=New-Object System.Windows.Forms.Button; $gdOk.Text='Close'; $gdOk.Location=New-Object System.Drawing.Point(342,330); $gdOk.Size=New-Object System.Drawing.Size(90,26); $gdOk.FlatStyle='Flat'; $gdOk.BackColor=[System.Drawing.Color]::FromArgb(45,112,173); $gdOk.ForeColor=[System.Drawing.Color]::White; $gdOk.Add_Click({ $gd.Close() }); $gd.Controls.Add($gdOk)
        $gd.AcceptButton=$gdOk
    Enable-SgKeyToggle $gd 0xBF  # v0.3.57: same key closes the window
        try { [void]$gd.ShowDialog($f) } finally { try { $gd.Dispose() } catch {} }
    }
    # v0.3.57: the shortcut handler. One KeyDown on the form (KeyPreview is
    # on) catches the keys BEFORE a focused text box eats them - Ctrl+Enter
    # in the prompt box would otherwise just insert a line break.
    $f.Add_KeyDown({
        param($sender,$e)
        try {
            $k=[System.Windows.Forms.Keys]$e.KeyCode
            $ctrl=$e.Control; $shift=$e.Shift; $alt=$e.Alt
            $handled=$true
            if($ctrl -and -not $shift -and -not $alt){
                switch($k){
                    ([System.Windows.Forms.Keys]::O){ try { $sgOptionsMenu.Show($optBtn,0,$optBtn.Height) } catch {} }
                    ([System.Windows.Forms.Keys]::G){ try { if($generate.Enabled){ $generate.PerformClick() } } catch {} }
                    ([System.Windows.Forms.Keys]::Enter){ try { if($generate.Enabled){ $generate.PerformClick() } } catch {} }
                    ([System.Windows.Forms.Keys]::P){ try { if($btnPause.Enabled){ $btnPause.PerformClick() } } catch {} }
                    ([System.Windows.Forms.Keys]::S){ try { if($btnSkip.Enabled){ $btnSkip.PerformClick() } } catch {} }
                    ([System.Windows.Forms.Keys]::M){ try { $miModels.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::L){ try { $miLora.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::B){ try { $miBench.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::E){ try { $miReport.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::H){ try { $miSetup.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::U){ try { $miEngine.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::K){ try { $miSwitch.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::T){ try { $miTex.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::OemPeriod){ try { if($cancel.Enabled){ $cancel.PerformClick() } } catch {} }
                    default { $handled=$false }
                }
                # v0.3.57 (user: 'Ctrl+/?'): the '/' key reports a layout-DEPENDENT
                # KeyCode (OemQuestion on US, Oem2/OemComma/OemBackslash on many
                # international layouts, Divide on the numpad). Match the raw
                # virtual-key value instead: OEM_2 (0xBF), numpad Divide (0x6F),
                # plus common adjacent OEM variants (0xE2 Oem102, 0xDC OemBack-
                # slash, 0xDF Oem8). Unmatched combos are logged once so an
                # exotic layout can be pinned from logs\sg-keydebug.txt.
                if(-not $handled){
                    if($e.KeyValue -in @(0xBF,0x6F,0xE2,0xDC,0xDF)){
                        try { Show-SgShortcutDialog } catch {}
                        $e.SuppressKeyPress=$true; $e.Handled=$true
                    } else {
                        try {
                            $kdbg=Join-Path (Join-Path $script:AppRoot 'logs') 'sg-keydebug.txt'
                            ('Ctrl+VK 0x{0:X2} ({1})' -f $e.KeyValue,$k) | Add-Content -LiteralPath $kdbg -Encoding UTF8
                        } catch {}
                    }
                }
            } elseif($ctrl -and $shift -and -not $alt){
                switch($k){
                    ([System.Windows.Forms.Keys]::O){ try { if($openOut.Enabled){ $openOut.PerformClick() } } catch {} }
                    ([System.Windows.Forms.Keys]::U){ try { $miUpdate.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::A){ try { $miAbout.PerformClick() } catch {} }
                    ([System.Windows.Forms.Keys]::P){ try { $miHistoryCode.PerformClick() } catch {} }
                    default { $handled=$false }
                }
            } elseif(-not $ctrl -and -not $shift -and -not $alt){
                # v0.3.57 (user request): SPACE toggles pause/resume - but only
                # when no text control owns the focus (a focused prompt/field
                # must keep typing spaces, so bail out there).
                if($k -eq [System.Windows.Forms.Keys]::Space){
                    $focusedOk=$true
                    try {
                        $fc=$f.ActiveControl
                        if($fc -is [System.Windows.Forms.TextBoxBase]){ $focusedOk=$false }
                    } catch {}
                    if($focusedOk -and $btnPause.Enabled){ try { $btnPause.PerformClick() } catch {} }
                }
                if($k -eq [System.Windows.Forms.Keys]::Escape){
                    # Esc cancels a running generation; with nothing running it
                    # does nothing (the window is NOT closed by accident).
                    $didCancel=$false
                    try { if($script:GenState.IsRunning -and $cancel.Enabled){ $cancel.PerformClick(); $didCancel=$true } } catch {}
                    $handled=$didCancel
                } else { $handled=$false }
            } else { $handled=$false }
        } catch {}
    })
    function Show-SgBenchmarkDialog {
        # Shows every recorded resolution/steps/speed-mode combination with its
        # real measured seconds per image, an estimate for the CURRENT main
        # window settings, and a quick benchmark runner for gaps in the table.
        # The bigger-job estimator at the bottom extrapolates the recorded
        # measurements to ANY size / steps / speed mode / image count.
        $g = New-Object System.Windows.Forms.Form
        $g.Text = 'Performance benchmarks'; $g.Size = New-Object System.Drawing.Size(780, 800); $g.StartPosition = 'CenterParent'; $g.FormBorderStyle = 'FixedDialog'; $g.MaximizeBox = $false
        $g.BackColor = $cPanel; $g.ForeColor = $cText; $g.Font = New-Object System.Drawing.Font('Segoe UI', 9); $g.KeyPreview = $true
        $hint = New-Object System.Windows.Forms.Label; $hint.Text = 'Measured seconds per image for every size / speed mode / step combination that ran on this PC. Times are engine render time per image (image-to-image and reference-edit runs are listed separately).'; $hint.Location = New-Object System.Drawing.Point(14, 10); $hint.Size = New-Object System.Drawing.Size(730, 30); $hint.ForeColor = $cMuted; $g.Controls.Add($hint)

        $grid = New-Object System.Windows.Forms.DataGridView
        $grid.AccessibleName = 'Recorded performance measurements'; $grid.TabIndex = 0; $grid.ReadOnly = $true; $grid.AllowUserToAddRows = $false; $grid.AllowUserToDeleteRows = $false; $grid.RowHeadersVisible = $false
        $grid.SelectionMode = 'FullRowSelect'; $grid.MultiSelect = $false; $grid.AutoSizeColumnsMode = 'Fill'; $grid.BorderStyle = 'None'
        $grid.BackgroundColor = [System.Drawing.Color]::FromArgb(16, 21, 30); $grid.GridColor = [System.Drawing.Color]::FromArgb(40, 50, 66)
        $grid.EnableHeadersVisualStyles = $false
        $grid.ColumnHeadersDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(25, 32, 45); $grid.ColumnHeadersDefaultCellStyle.ForeColor = [System.Drawing.Color]::FromArgb(200, 210, 225)
        $grid.DefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(16, 21, 30); $grid.DefaultCellStyle.ForeColor = $cText
        $grid.Location = New-Object System.Drawing.Point(14, 44); $grid.Size = New-Object System.Drawing.Size(734, 300); $g.Controls.Add($grid)
        foreach ($n in @('Resolution', 'Mode', 'Type', 'Engine steps', 'Avg / image', 'Runs', 'Last recorded')) {
            $c = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $c.Name = $n; $c.HeaderText = $n; $c.ReadOnly = $true
            if ($n -eq 'Resolution' -or $n -eq 'Avg / image' -or $n -eq 'Last recorded') { $c.FillWeight = 22 } else { $c.FillWeight = 10 }
            [void]$grid.Columns.Add($c)
        }

        $estLabel = New-Object System.Windows.Forms.Label; $estLabel.Location = New-Object System.Drawing.Point(14, 352); $estLabel.Size = New-Object System.Drawing.Size(734, 44); $estLabel.ForeColor = [System.Drawing.Color]::FromArgb(125, 205, 164); $g.Controls.Add($estLabel)

        $fillGrid = {
            $grid.Rows.Clear()
            $list = Load-SgBenchmarks
            $groups = @{}
            foreach ($e in $list) {
                # Old benchmark files can still carry a HiresScale field from
                # the removed detail-regeneration runs; those entries simply
                # group by their recorded scale value (0 = plain run).
                $hr = 0.0; if ($e.PSObject.Properties['HiresScale']) { $hr = [double]$e.HiresScale }
                $isRef = $false; if ($e.PSObject.Properties['Reference']) { $isRef = [bool]$e.Reference }
                $k = ('{0}x{1}|{2}|{3}|{4}|{5}|{6}' -f $e.W, $e.H, $e.SpeedMode, $e.Steps, [bool]$e.Img2Img, $isRef, $hr)
                if (-not $groups.Contains($k)) { $groups[$k] = @{ Sum = 0.0; Runs = 0; Last = '' ; W = $e.W; H = $e.H; Mode = $e.SpeedMode; Steps = $e.Steps; I2I = [bool]$e.Img2Img; Ref = $isRef; Hr = $hr } }
                $groups[$k].Sum += ([double]$e.SecondsPerImage * [int]$e.Images)
                $groups[$k].Runs += [int]$e.Images
                if ([string]$e.Date -gt $groups[$k].Last) { $groups[$k].Last = [string]$e.Date }
            }
            $rows = @($groups.Values | Sort-Object { -([double]$_.W * $_.H) }, { -[int]$_.Steps })
            foreach ($r0 in $rows) {
                $avg = if ($r0.Runs -gt 0) { $r0.Sum / $r0.Runs } else { 0 }
                [void]$grid.Rows.Add(@(
                    ('{0} x {1}' -f $r0.W, $r0.H),
                    $r0.Mode,
                    $(if ($r0.Hr -ge 1.5) { ('img2img + highres {0}x' -f ([string]$r0.Hr).Replace(',', '.')) } elseif ($r0.Ref) { 'reference' } elseif ($r0.I2I) { 'img2img' } else { 'fresh' }),
                    ([string]$r0.Steps),
                    (Format-SgFixedTime $avg),
                    ([string]$r0.Runs),
                    $r0.Last
                ))
            }
            if ($rows.Count -eq 0) { [void]$grid.Rows.Add(@('No data yet - generate images or run the quick benchmark', '', '', '', '', '', '')) }
        }

        $refreshEstimate = {
            try {
                $wi = [int]$wBox.Text; $he = [int]$hBox.Text; $stn = [int]$steps.Text
                $mode = switch ([string]$speedCombo.SelectedItem) { '~2x faster (70%)' { '2x' } '~4x faster (50%)' { '4x' } default { 'Exact' } }
                $bm = Get-SgBenchmarkEstimate $wi $he $mode $stn $false
                if ($bm) {
                    $estLabel.Text = ('Estimated for your current settings ({0} x {1}, {2}, {3} steps): ~{4} per image  -  ~{5} for a batch of 16.{6}Based on the measured run: {7}.' -f $wi, $he, $mode, $stn, (Format-SgFixedTime $bm.Sec), (Format-SgFixedTime ($bm.Sec * 16)), [Environment]::NewLine, $bm.Based)
                } else {
                    $estLabel.Text = 'No benchmark data yet for an estimate - generate a few images (or run the quick benchmark below) and this fills in automatically.'
                }
            } catch { $estLabel.Text = 'Estimate unavailable.' }
        }
        & $fillGrid
        & $refreshEstimate

        $runBtn = Add-Button $g 'Run quick benchmark...' 14 406 200 32; $runBtn.AccessibleName = 'Run quick benchmark'; $runBtn.TabIndex = 1
        $runBtn.Add_Click({
            if ($script:GenState.IsRunning) { [System.Windows.Forms.MessageBox]::Show($g, 'A generation is running. Wait for it to finish first.', 'Benchmarks') | Out-Null; return }
            # Keep the quick benchmark inside the range that the CURRENT
            # model/backend can execute. Full-BF16 Vulkan is verified safe at
            # 512 and 1024 square, but the engine crashes at 2048 square on a
            # 12 GB card. A benchmark must never be the thing that crashes it.
            $benchSizes = @(@(512,512),@(1024,1024),@(2048,2048))
            # v0.3.57 (user: 'why won't benchmark run on the big model, generate works 4K?'):
            # the 2048 crash pre-dates Auto-fit. With Auto-fit ON the engine does
            # component placement (te=cpu on full-BF16 Vulkan), and a live 4K
            # generation completes - so the artificial cap is disabled there.
            $benchSizes = @($benchSizes | Where-Object { (([string]$script:Settings.AutoFit -eq '1') -or -not (Test-SgVulkanBf16RenderLimit ([string]$script:Settings.Backend) ([string]$script:Settings.LlmPath) ([int]$_[0]) ([int]$_[1]) 'Exact')) })
            $benchSizeText = (@($benchSizes | ForEach-Object { "$([int]$_[0]) x $([int]$_[1])" }) -join ', ')
            $benchLimitNote = ''
            if ($benchSizes.Count -lt 3 -and [string]$script:Settings.AutoFit -ne '1') { $benchLimitNote = "`r`n`r`nThe 2048 x 2048 case is omitted for this full-BF16 Vulkan configuration because it exceeds the verified-safe VRAM range on a 12 GB card." }
            $quickAnswer = [System.Windows.Forms.MessageBox]::Show($g, "The quick benchmark renders $($benchSizes.Count) test image(s) ($benchSizeText) at 8 steps each with your current sampler settings.$benchLimitNote`r`n`r`nThey run one after another in a 'benchmarks' folder (not in your output list) and their measured times fill the table above.`r`n`r`nStart now? (Roughly a few minutes on most GPUs.)", 'Quick benchmark', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
            if ($quickAnswer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            $script:BenchQueue.Clear()
            # 'Default (model)' is the DISPLAY label in the options dialog, not an
            # engine value: like every other queue path (the generate button), an
            # empty value makes the engine flag be OMITTED so the model keeps its
            # own default. Passing the label verbatim made sd-cli reject the
            # command ('unknown argument: (model)').
            $benchSampler = [string]$script:Settings.SamplingMethod; if ($benchSampler -eq 'Default (model)') { $benchSampler = '' }
            $benchSched = [string]$script:Settings.Scheduler; if ($benchSched -eq 'Default (model)') { $benchSched = '' }
            foreach ($sz in $benchSizes) {
                [void]$script:BenchQueue.Add([pscustomobject]@{ File = ''; W = [int]$sz[0]; H = [int]$sz[1]; Seed = 42; Prompt = 'benchmark speed test'; NegativePrompt = ''; SamplingMethod = $benchSampler; Scheduler = $benchSched; Strength = 0.6; Steps = 8; Cfg = [double]$script:Settings.CfgScale; Tag = 'bench'; FreshRender = $true })
            }
            $script:BenchTotal = $script:BenchQueue.Count
            $script:BenchStartedAt = Get-Date
            $g.Close()
            Start-SgNextBench
        })
        $clearBtn = Add-Button $g 'Clear recorded data...' 226 406 180 32; $clearBtn.AccessibleName = 'Clear recorded benchmark data'; $clearBtn.TabIndex = 2
        $clearBtn.Add_Click({
            $a = [System.Windows.Forms.MessageBox]::Show($g, 'Delete ALL recorded benchmark data? Times are re-learned as you keep generating.', 'Clear benchmark data', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($a -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            Save-SgBenchmarks (New-Object System.Collections.ArrayList)
            & $fillGrid
            & $refreshEstimate
        })
        $closeBtn = Add-Button $g 'Close' 660 406 88 32; $closeBtn.TabIndex = 3
        $closeBtn.Add_Click({ $g.Close() })

        # --- Bigger-job estimator -------------------------------------------
        # Type ANY size, steps, speed mode and image count: the expected per
        # image and total render time is extrapolated from the benchmark store
        # (scaled by render megapixels x engine steps, same rule as the live
        # ETA). Answering 'what would a bigger job take' without rendering it.
        $calcHead = New-Object System.Windows.Forms.Label; $calcHead.Text = 'Bigger jobs - what would it take? (extrapolated from the measured data above)'; $calcHead.Location = New-Object System.Drawing.Point(14, 446); $calcHead.Size = New-Object System.Drawing.Size(734, 20); $calcHead.ForeColor = $cMuted; $g.Controls.Add($calcHead)
        function New-BenchCalcField([int]$lx, [string]$cap, [int]$capW, [int]$bx, [int]$bw) {
            $l = New-Object System.Windows.Forms.Label; $l.Text = $cap; $l.Location = New-Object System.Drawing.Point($lx, 474); $l.Size = New-Object System.Drawing.Size($capW, 18); $l.ForeColor = $cMuted; $g.Controls.Add($l)
            $b = New-Object System.Windows.Forms.TextBox; $b.Location = New-Object System.Drawing.Point($bx, 470); $b.Size = New-Object System.Drawing.Size($bw, 23); $g.Controls.Add($b); return $b
        }
        $cbW = New-BenchCalcField 14 'Width' 46 62 52
        $cbH = New-BenchCalcField 126 'Height' 48 176 52
        $cbS = New-BenchCalcField 242 'Steps' 42 286 46
        $cbN = New-BenchCalcField 346 'Images' 46 394 50
        $cbW.Text = [string]$wBox.Text; $cbH.Text = [string]$hBox.Text; $cbS.Text = [string]$steps.Text
        try { $cbN.Text = [string]([int]$count.Text) } catch { $cbN.Text = '16' }
        $cbMLbl = New-Object System.Windows.Forms.Label; $cbMLbl.Text = 'Mode'; $cbMLbl.Location = New-Object System.Drawing.Point(450, 474); $cbMLbl.Size = New-Object System.Drawing.Size(42, 18); $cbMLbl.ForeColor = $cMuted; $g.Controls.Add($cbMLbl)
        $cbM = New-Object System.Windows.Forms.ComboBox; $cbM.DropDownStyle = 'DropDownList'; [void]$cbM.Items.AddRange(@('Exact', '2x', '4x')); $cbM.SelectedIndex = 0; $cbM.Location = New-Object System.Drawing.Point(494, 470); $cbM.Size = New-Object System.Drawing.Size(82, 23); $g.Controls.Add($cbM); Set-SgComboTheme $cbM $g
        $calcBtn = Add-Button $g 'Estimate time...' 594 468 154 28; $calcBtn.AccessibleName = 'Estimate render time and GPU energy'; $calcBtn.TabIndex = 8
        $calcOut = New-Object System.Windows.Forms.Label; $calcOut.Location = New-Object System.Drawing.Point(14, 506); $calcOut.Size = New-Object System.Drawing.Size(734, 88); $calcOut.ForeColor = [System.Drawing.Color]::FromArgb(125, 205, 164); $g.Controls.Add($calcOut)
        $calcBtn.Add_Click({
            try {
                $wi = [int]$cbW.Text; $he = [int]$cbH.Text; $stn = [int]$cbS.Text; $n = [int]$cbN.Text
                $gpuName = ''; try { $g0 = @($script:Inventory | Where-Object { -not $_.IsVirtual } | Select-Object -First 1); if ($g0) { $gpuName = [string]$g0.Name } } catch {}
                $tdp = Get-SgGpuTdp $gpuName
                # Power / energy: rated GPU watts x render time. The rest of the
                # PC (CPU, board, fans, monitor) adds roughly 50-150 W on top.
                $gpuLine = $(if ($tdp) { ('GPU power: your {0} is rated {1} W - rendering for 1 hour uses about {2:N2} kWh, an 8-hour overnight run about {3:N2} kWh (GPU only; the rest of the PC adds roughly 50-150 W).' -f $gpuName, $tdp, ($tdp / 1000.0), (8 * $tdp / 1000.0)) } elseif ($gpuName) { ('GPU power: no rated wattage known for {0} - typical modern GPUs draw 150-350 W while rendering.' -f $gpuName) } else { 'GPU power: no GPU detected for a wattage estimate.' })
                if ($wi -lt 64 -or $he -lt 64) { $calcOut.Text = 'Sizes below 64 x 64 cannot be rendered.'; return }
                if ($n -lt 1) { $calcOut.Text = 'Image count must be 1 or more.'; return }
                $mode = [string]$cbM.SelectedItem
                $bm = Get-SgBenchmarkEstimate $wi $he $mode $stn $false
                if (-not $bm) { $calcOut.Text = 'No benchmark data yet to extrapolate from - generate a few images or run the quick benchmark first.' + [Environment]::NewLine + $gpuLine; return }
                $tot = [double]$bm.Sec * $n
                $energy = $(if ($tdp) { ('  ->  about {0:N2} kWh of GPU power for the job.' -f ($tot / 3600.0 * $tdp / 1000.0)) } else { '' })
                $calcOut.Text = ('{0} x {1} at {2} steps, {3} speed: ~{4} per image  ->  ~{5} for all {6} images (one engine run; the model loads once).{7}Extrapolated from the measured run: {8}.{9}{10}{11}' -f $wi, $he, $stn, $mode, (Format-SgFixedTime $bm.Sec), (Format-SgDuration $tot), $n, [Environment]::NewLine, $bm.Based, [Environment]::NewLine, $gpuLine, $energy)
            } catch { $calcOut.Text = 'Enter whole numbers in every field (e.g. 1360, 768, 25, 16).' }
        })
        $tip = New-Object System.Windows.Forms.ToolTip; $tip.AutoPopDelay=300000; $tip.InitialDelay = 300; Add-SgTipDispose $tip $runBtn
        $tip.SetToolTip($runBtn, 'Renders 3 tiny test images to fill the table quickly.'+"`r`n"+'Full-size times still come from your real generations.')
        $tip.SetToolTip($clearBtn, 'Deletes benchmarks.json - all measured times are forgotten.')
        $tip.SetToolTip($calcBtn, 'Estimates render time and GPU power for any size, steps, speed mode'+"`r`n"+'and image count, from measured benchmark data.')
        # --- POWER METER (v0.1.87) ------------------------------------------
        # Cumulative GPU energy: the SESSION since this app start (memory),
        # TODAY and ALL TIME (config\energy.json). Recorded draw is measured
        # via nvidia-smi when present, otherwise estimated from the rated
        # GPU power - each bucket says how much of it was measured.
        $powerHead = New-Object System.Windows.Forms.Label; $powerHead.Text = 'Power meter - GPU energy while rendering'; $powerHead.Location = New-Object System.Drawing.Point(14, 600); $powerHead.Size = New-Object System.Drawing.Size(734, 20); $powerHead.ForeColor = $cMuted; $g.Controls.Add($powerHead)
        $powerOut = New-Object System.Windows.Forms.Label; $powerOut.Location = New-Object System.Drawing.Point(14, 624); $powerOut.Size = New-Object System.Drawing.Size(734, 82); $powerOut.ForeColor = $cText; $g.Controls.Add($powerOut)
        $powerBtn = Add-Button $g 'Refresh power' 14 714 120 28; $powerBtn.AccessibleName = 'Refresh GPU power totals'; $powerBtn.TabIndex = 9
        $powerClear = Add-Button $g 'Reset all-time...' 142 714 130 28; $powerClear.AccessibleName = 'Reset GPU power totals'; $powerClear.TabIndex = 10
        $updatePower = {
            $sum = Get-SgEnergySummary
            $fmt = { param($b) ('{0:N3} kWh over {1} across {2} run(s), {3} image(s)' -f ([double]$b.Wh / 1000.0), (Format-SgDuration ([double]$b.Seconds)), [int]$b.Runs, [int]$b.Images) }
            $sessLine = ('Session (since this app start):  {0}' -f (& $fmt $script:SessionEnergy))
            $dayLine = ('Today ({0}):  {1}' -f $sum.Date, (& $fmt $sum.Day))
            # All time with its start: the tracking start date, how long ago
            # that was, and the average watts over the whole history.
            $allLine = $(if ($sum.Started) {
                $age = $(if ([string]$sum.Started -eq [string]$sum.Date) { 'started today' } else {
                    $sd = [datetime]::ParseExact($sum.Started, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
                    $dAgo = [int]([datetime]::Today - $sd.Date).TotalDays
                    if ($dAgo -le 1) { '1 day ago' } else { ('{0} days ago' -f $dAgo) }
                })
                $avgW = ''
                if ([double]$sum.AllTime.Seconds -gt 0) {
                    $avgW = (' - ~{0} W average' -f [int][Math]::Round(([double]$sum.AllTime.Wh * 3600.0) / [double]$sum.AllTime.Seconds, 0))
                }
                ('All time (since {0} - {1}):  {2}{3}' -f ([string]$sum.Started), ([string]$age), (& $fmt $sum.AllTime), ([string]$avgW))
            } else { ('All time:  {0}' -f (& $fmt $sum.AllTime)) })
            $methLine = $(if ($sum.AllTime.Wh -gt 0) { ('of which {0:N3} kWh measured directly (nvidia-smi); the rest is estimated from the GPU rating.' -f ([double]$sum.AllTime.MeasuredWh / 1000.0)) } else { 'No energy recorded yet - it fills in automatically as you render.' })
            $liveLine = ''
            $st = $script:GenState
            if ($st.IsRunning -and $null -ne $st.Process -and -not $st.Process.HasExited -and $null -ne $st.PowerLastW -and [double]$st.PowerLastW -gt 0) {
                $liveLine = ('Right now: ~{0} W {1}.' -f [int][Math]::Round([double]$st.PowerLastW, 0), $(if ([bool]$st.PowerLastMeasured) { '(measured)' } else { '(estimate)' }))
            }
            $powerOut.Text = (($sessLine, $dayLine, $allLine, $methLine, $liveLine) -join [Environment]::NewLine)
        }
        & $updatePower
        $powerBtn.Add_Click({ & $updatePower })
        $powerClear.Add_Click({
            $a = [System.Windows.Forms.MessageBox]::Show($g, 'Reset the recorded POWER usage (day and all-time totals in config\energy.json)? The benchmark time table is NOT touched.', 'Reset power totals', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($a -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            $ledger = [pscustomobject]@{ Days = New-Object System.Collections.ArrayList; AllTime = (New-SgEnergyBucket) }
            Save-SgEnergy $ledger
            & $updatePower
        })
        $tip.SetToolTip($powerBtn, 'Reloads the session / today / all-time energy numbers.')
        $tip.SetToolTip($powerClear, 'Zeroes the cumulative power totals (day + all time).'+"`r`n"+'Per-run benchmark times are not touched.')
        $g.AcceptButton = $closeBtn
    Enable-SgKeyToggle $g 0x42  # v0.3.57: same key closes the window
        [void]$g.ShowDialog($f)
        $g.Dispose()
    }

    # (v0.1.98: Benchmarks and Error report live in the header Options menu.)
    # Compact flow layout (v0.1.98): the action row, the two-line status and
    # the progress bar sit directly below the generation controls. Since
    # Output folder / Model files / Error report / Benchmarks moved into the
    # header Options menu, the layout follows prompt growth on taller resizes.
    # The base row starts at y=356; status and progress flow below it.
    function Update-SgLeftActionLayout([int]$PromptExtra=0) {
        $rowY = 356 + $PromptExtra
        # v0.3.52 (user: 'when smallest window and you generate, half of the
        # progress bar is eaten'): the row sits at 356+shift, but a short
        # panel can END above it - the status line and the progress bar then
        # hang past the panel edge and are clipped. Pin the row to the panel
        # bottom (status 34 + 4 + progress 14 = 86 from the bottom) whenever
        # the window is too short for the fixed row.
        try {
            $bottomRowY = [int]$left.ClientSize.Height - 86
            if($bottomRowY -ge 0 -and $rowY -gt $bottomRowY){ $rowY = $bottomRowY }
        } catch {}
        # v0.3.46: the row FLOWS left-to-right with measured gaps instead of
        # the old fixed Left positions - 'Layout: inpaint' (longer caption)
        # made the fixed positions overlap the neighbouring buttons at
        # runtime (user report). Qwen audit finding 1: the panel can be
        # NARROWER than 600px (window resize / MinimumSize) - compress gaps
        # and shrink the two widest buttons instead of clipping the 'x'.
        # v0.3.46 (user): Generate/Layout/Open output (plus the layout x)
        # live in the stack beside the fixed prompt (see
        # Update-SgWorkspaceLayout) - the flow row carries only
        # Cancel / Pause / Skip.
        $row = @($cancel,$btnPause,$btnSkip)
        $x = 18; $gap = 6
        try {
            $sumW = 0; foreach($c in $row){ $sumW += [int]$c.Width }
            $avail = [int]$left.ClientSize.Width - 12
            if(($x + $sumW + (2*$gap)) -gt $avail){
                $gap = [Math]::Max(2, [int][Math]::Floor(($avail - $x - $sumW) / 2))
                $over = ($x + $sumW + (6*$gap)) - $avail
                if($over -gt 0){
                    $cut = [Math]::Min($over, [Math]::Max(0, ([int]$layoutBtn.Width - 70)))
                    if($cut -gt 0){ $layoutBtn.Width = [int]$layoutBtn.Width - $cut; $over -= $cut }
                    $cut2 = [Math]::Min($over, [Math]::Max(0, ([int]$openOut.Width - 74)))
                    if($cut2 -gt 0){ $openOut.Width = [int]$openOut.Width - $cut2 }
                }
            }
        } catch {}
        foreach ($c in $row) {
            $c.Location = New-Object System.Drawing.Point($x, $rowY)
            $x += $c.Width + $gap
        }
        $status.Location = New-Object System.Drawing.Point(18, ($rowY + 38))
        $prog.Location = New-Object System.Drawing.Point(18, ($rowY + 72))
    }
    # (First placement happens after the status line and progress bar are
    # created - see the call directly below $prog.)
    # Hover explanations for every control, so nothing is guesswork.
    $tip=New-Object System.Windows.Forms.ToolTip; $tip.AutoPopDelay=300000; $tip.InitialDelay=300; $tip.ReshowDelay=300; Add-SgTipDispose $tip $enabledOptionsBtn
    $tip.SetToolTip($enabledOptionsBtn,'Shows which generation options are currently active'+"`r`n"+'(negative prompt, sampler, scheduler, step cache...).')
    $tip.SetToolTip($optBtn,'Options: prompt history code, model files, LoRAs,'+"`r`n"+'benchmarks, log & report, window texture, update, reset.')
    $tip.SetToolTip($generate,'Renders your prompt. Faster modes draft small and enlarge;'+"`r`n"+'Exact renders full size and steps.')
    $tip.SetToolTip($cancel,'Stops the current generation and its engine processes.')
    $tip.SetToolTip($openOut,'Opens the output folder in Explorer.')
    $tip.SetToolTip($btnSkip,'Stops the image currently being rendered and moves on to the next'+"`r`n"+'one of the batch. Images already saved are kept.')
    $tip.SetToolTip($speedCombo,'How new images are rendered: Exact (full quality), or a faster draft'+"`r`n"+'mode that renders small and enlarges (70% or 50% of the size).')
    # v0.3.46 (user): the Layout button now tells the whole story.
    try { $tip.SetToolTip($layoutBtn,'Compose the picture before rendering: background + subject the engine'+"`r`n"+'repaints. Full manual: the ? button in the editor.') } catch {}
    $tip.SetToolTip($alphaCutBtn,'Cut the flat background out of the selected image into a transparent copy.'+"`r`n"+'Needs a plain background; refuses busy scenes.')
    try { $tip.SetToolTip($layoutClear,'Discard the composed layout. Generate then goes back to pure'+"`r`n"+'text-to-image (no init image is sent to the engine).') } catch {}
    $tip.SetToolTip($negBtn,'Generation settings: negative prompt, sampler and scheduler.')
    $tip.SetToolTip($prompt,'Describe the image you want.'+"`r`n"+'Pasted multi-line text is flattened to one line automatically.')
    $tip.SetToolTip($historyPick,'Recent prompts (needs the history code to have been entered).')
    $tip.SetToolTip($resetHistoryCode,'Saved prompts (the Recent list). The button text shows the current state;'+"`r`n"+'the menu offers the actions that make sense for it - typing the code,'+"`r`n"+'changing or resetting it, or turning history on or off.')
    $tip.SetToolTip($paste,'Fills the prompt box from the clipboard.')
    $tip.SetToolTip($style,'Visual style added to your prompt: photorealistic, anime, fantasy art,'+"`r`n"+'cyberpunk, ... None (no style) sends your prompt exactly as typed.')
    $tip.SetToolTip($res,'Common aspect ratios and sizes - picking one fills the Width and Height boxes.')
    $tip.SetToolTip($wBox,'Image width in pixels (64 to 8192).')
    $tip.SetToolTip($hBox,'Image height in pixels (64 to 8192).')
    $tip.SetToolTip($steps,'More steps = more refined detail and slower rendering.'+"`r`n"+'25-50 is a good range; this model is tuned around 50.')
    $tip.SetToolTip($cfg,'How strictly the image follows the prompt: low = freedom, high = burned'+"`r`n"+'colors. This model likes ~3. The ? button has details.')
    $tip.SetToolTip($cfgHelp,'Explains what CFG scale does: how strictly the image follows your prompt.')
    $tip.SetToolTip($count,'How many images to render in one batch. No hard limit - very large batches ask first.')
    $tip.SetToolTip($seed,'Same seed + same prompt = the same image. -1 picks a random seed each run.')
    $tip.SetToolTip($out,'Where finished images are saved (Options > Output folder).')
    # Two-line status (v0.1.91, kept): progress %, step N/M, ETA, watts and
    # notes wrap over TWO lines. v0.1.96: the y position is set by
    # Update-SgLeftActionLayout (flows below the action row); the anchor
    # is now Top so the flow layout owns the position.
    $status=New-Object System.Windows.Forms.Label; $status.Text='Ready'; $status.Location=New-Object System.Drawing.Point(18,376); $status.Size=New-Object System.Drawing.Size(564,34); $status.Anchor='Top,Left,Right'; $status.ForeColor=$cMuted; $status.Font=New-Object System.Drawing.Font('Consolas',9); $left.Controls.Add($status)
    # Progress bar (v0.1.96): flows below the status line, full panel width.
    # (It used to be pinned to the very bottom edge with a Bottom anchor;
    # the flow layout replaces that.) All the numbers (% overall, step N/M,
    # ETA) live in the status line directly above; the old right-side
    # numeric readout was removed (it duplicated them).
    $prog=New-Object System.Windows.Forms.ProgressBar; $prog.Location=New-Object System.Drawing.Point(18,412); $prog.Size=New-Object System.Drawing.Size(564,14); $prog.Anchor='Top,Left,Right'; $prog.Style='Blocks'; $prog.Visible=$false; $left.Controls.Add($prog)
    Update-SgLeftActionLayout

    Add-Label $right 'Output preview' 16 14 200 | Out-Null
    $preview=New-Object System.Windows.Forms.PictureBox; $preview.Location=New-Object System.Drawing.Point(16,42); $preview.Size=New-Object System.Drawing.Size(383,285); $preview.Anchor='Top,Left,Right'; $preview.SizeMode='Zoom'; $preview.BackColor=[System.Drawing.Color]::FromArgb(13,17,24); $right.Controls.Add($preview)
    $filesTitle=Add-Label $right 'Generated files  (right-click: info or delete)' 16 342 340
    # v0.3.12: at the smallest window size this label ran past the panel edge
    # and was clipped ('...or delet'). It is now width-bound to the right
    # panel (anchored Left,Right) with AutoEllipsis, so it degrades to
    # '...' instead of hard clipping at any window width, and a tooltip
    # always shows the full text.
    $filesTitle.AutoSize=$false; $filesTitle.AutoEllipsis=$true; $filesTitle.TextAlign='MiddleLeft'
    $filesTitle.Width=[Math]::Max(80,$right.ClientSize.Width-32); $filesTitle.Anchor='Top,Left,Right'
    $filesTip=New-Object System.Windows.Forms.ToolTip; $filesTip.AutoPopDelay=300000; $filesTip.InitialDelay=300; Add-SgTipDispose $filesTip $filesTitle
    $filesTip.SetToolTip($filesTitle,'Generated files (right-click: info or delete)')
    function Copy-SgImageUnlocked([string]$path) {
        # Returns a Bitmap copy of an image file without keeping the file
        # locked. Image.FromFile holds a file lock for the lifetime of the
        # image, which blocked deleting the file while it was shown in the
        # preview. The copy decouples the control from the file on disk.
        try {
            $src=[System.Drawing.Image]::FromFile($path)
            try { return New-Object System.Drawing.Bitmap($src) } finally { $src.Dispose() }
        } catch { return $null }
    }

    $fileList=New-Object System.Windows.Forms.ListBox; $fileList.Location=New-Object System.Drawing.Point(16,368); $fileList.Size=New-Object System.Drawing.Size(383,150); $fileList.Anchor='Top,Left,Right'; $fileList.SelectionMode='MultiExtended'; $fileList.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $fileList.ForeColor=$cText; $right.Controls.Add($fileList)
    $fileList.Add_SelectedIndexChanged({
        if($fileList.SelectedItem){
            $p=[string]$fileList.SelectedItem
            $script:SelectedFile=$p
            if(-not (Test-Path -LiteralPath $p)){
                # The file was deleted, renamed or moved OUTSIDE Sootglass (by
                # hand, OneDrive, a backup tool...). Prune every dead entry
                # so the list matches the disk again - otherwise deleted files
                # re-render and info would keep failing on dead paths.
                $fileList.ClearSelected()
                $removed=0
                for($i=$fileList.Items.Count-1;$i -ge 0;$i--){
                    $ip=[string]$fileList.Items[$i]
                    if(-not (Test-Path -LiteralPath $ip)){ $fileList.Items.RemoveAt($i); [void]$script:GeneratedFiles.Remove($ip); $removed++ }
                }
                $script:SelectedFile=$null
                # Same rule as a Sootglass delete: the preview goes blank, no
                # other image is auto-shown. Click a file to view it again.
                try { $old=$preview.Image; $preview.Image=$null; if($old){ $old.Dispose() } } catch {}
                $fileList.ClearSelected()
                $status.Text=('Removed {0} list entr(ies): their file(s) no longer exist on disk (deleted, renamed or moved outside Sootglass).' -f $removed)
                return
            }
            try{$newImg=Copy-SgImageUnlocked $p;if($newImg){$old=$preview.Image;$preview.Image=$newImg;if($old){$old.Dispose()}}}catch{}
        }
    })
    function Restore-SgGeneratedPreview {
        if($fileList.Items.Count -gt 0){
            $fileList.ClearSelected()
            $fileList.SelectedIndex=0
        } else {
            $script:SelectedFile=$null
            try { $old=$preview.Image; $preview.Image=$null; if($old){$old.Dispose()} } catch {}
        }
    }
    # A plain right-click does not change the ListBox selection - select the
    # file under the cursor first, so Info and Delete always act on that file.
    # With multi-select, right-clicking a file that is ALREADY part of the
    # current selection keeps the whole selection (so Delete can act on it).
    $fileList.Add_MouseClick({ param($sender,$e) if($e.Button -eq [System.Windows.Forms.MouseButtons]::Right){ $idx=$fileList.IndexFromPoint($e.Location); if($idx -ge 0 -and -not $fileList.SelectedIndices.Contains($idx)){ $fileList.SelectedIndex=$idx } } })
    $fileMenu=New-Object System.Windows.Forms.ContextMenuStrip
    $miInfo=$fileMenu.Items.Add('Show image info (prompt, seed, settings)...')
    $miDelete=$fileMenu.Items.Add('Delete selected file(s)...')
    $miDeleteAll=$fileMenu.Items.Add('Delete ALL files...')
    $fileList.ContextMenuStrip=$fileMenu
    $miInfo.Add_Click({ Show-SgImageInfo })
    $miDelete.Add_Click({ Remove-SgSelectedFiles $false })
    $miDeleteAll.Add_Click({ Remove-SgSelectedFiles $true })
    $fileMenu.ShowItemToolTips=$true
    Set-SgMenuTipDelay $fileMenu
    $miDelete.ToolTipText='Delete the selected image(s) and their sidecars from disk'+"`r`n"+'(asks first). Ctrl+click or Shift+click selects several.'
    $miDeleteAll.ToolTipText='Delete every image in the list and its sidecar from disk (asks first, shows the total size freed).'
    $miInfo.ToolTipText='Shows what is stored for this image: prompt, negative prompt,'+"`r`n"+'seed, size, steps, CFG, speed mode, sampler, scheduler.'+"`r`n"+'The prompt is decrypted only when the history code was entered.'
    # Show ALL previously generated images at startup, not just this session's:
    # scan the output folder and list everything (oldest first, newest selected).
    # ONE list builder used at startup and after deletions.
    # v0.3.53: the definition used to sit INSIDE the startup try block after
    # fallible statements - one throw (e.g. invalid OutputPath characters)
    # and every later caller died with CommandNotFoundException, silently
    # hidden by the catch {}. The builder is now self-contained (computes
    # its own output folder, tolerates unreadable folders) and defined
    # before any fallible statement.
    function Update-SgFileList {
        $fileList.Items.Clear()
        try { $script:GeneratedFiles.Clear() } catch {}
        $existing=@()
        try {
            $outFolder=Get-AbsoluteAppPath ([string]$script:Settings.OutputPath)
            if(Test-Path -LiteralPath $outFolder){
                $existing = @(Get-ChildItem -LiteralPath $outFolder -Filter 'MOSS_*.png' -File -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath $outFolder -Filter 'Sootglass_*.png' -File -ErrorAction SilentlyContinue) | Sort-Object LastWriteTime -Descending
            }
        } catch {}
        # Newest FIRST (user: the last generated file should be on
        # top and highlighted, not the first ever made).
        foreach ($fi in $existing) {
            [void]$fileList.Items.Add($fi.FullName); [void]$script:GeneratedFiles.Add($fi.FullName)
        }
        if ($fileList.Items.Count -gt 0 -and -not $script:SelectedFile) { $fileList.SelectedIndex = 0 }
    }
    try {
        $outFolder=Get-AbsoluteAppPath ([string]$script:Settings.OutputPath)
        if(Test-Path -LiteralPath $outFolder){
            # One-time sidecar migration: versions up to 0.1.76 wrote the
            # per-image .json sidecars NEXT to the images; since 0.1.77 they
            # live in the 'metadata' subfolder so the output folder only shows
            # pictures. Move every MOSS_* sidecar that is still sitting in the
            # output root (never overwrite - if the same name already exists
            # in metadata, that newer copy wins and the old one stays).
            try {
                $legacySides=@((Get-ChildItem -LiteralPath $outFolder -Filter 'MOSS_*.json' -File -ErrorAction SilentlyContinue) + (Get-ChildItem -LiteralPath $outFolder -Filter 'Sootglass_*.json' -File -ErrorAction SilentlyContinue))
                if($legacySides.Count -gt 0){
                    $metaDir=Join-Path $outFolder 'metadata'
                    if(-not (Test-Path -LiteralPath $metaDir -PathType Container)){ New-Item -ItemType Directory -Path $metaDir -Force | Out-Null }
                    foreach($js in $legacySides){
                        $target=Join-Path $metaDir $js.Name
                        if(-not (Test-Path -LiteralPath $target -PathType Leaf)){ Move-Item -LiteralPath $js.FullName -Destination $target -Force -ErrorAction SilentlyContinue }
                    }
                }
            } catch {}
            [void](Update-SgFileList)
            if($fileList.Items.Count -gt 0 -and -not $script:SelectedFile){ $fileList.SelectedIndex=0 }
        }
    } catch {}
    $log=New-Object System.Windows.Forms.TextBox; $log.Multiline=$true; $log.ReadOnly=$true; $log.ScrollBars='Vertical'; $log.Location=New-Object System.Drawing.Point(16,560); $log.Size=New-Object System.Drawing.Size(383,130); $log.Anchor='Top,Left'; $log.BackColor=[System.Drawing.Color]::FromArgb(13,17,24); $log.ForeColor=$cMuted; $right.Controls.Add($log)
    # The generation log is collapsed by default, like the model files; the
    # freed space goes to the preview and the file list.
    $logToggle=Add-Button $right 'Generation log  [+]' 16 535 150 27
    $logToggle.Add_Click({
        $script:LogVisible = -not $script:LogVisible
        $logToggle.Text = if ($script:LogVisible) { 'Generation log  [-]' } else { 'Generation log  [+]' }
        Update-SgRightLayout
    })
    function Update-SgRightLayout {
        # One layout for all window states. The old maximized special case
        # HID the Generated Files box, its title and the log when the window
        # was maximized - the user lost the file list exactly when more space
        # made it most useful (user report: 'when i maximize sg, the
        # generated files box disappears'). The normal formula scales with
        # the panel size, so it works for maximized too: the preview grows,
        # the file list and the log stay usable.
        $filesTitle.Visible = $true
        $fileList.Visible = $true
        $panelHeight = $right.ClientSize.Height
        $fileHeight = [Math]::Min(150,[Math]::Max(56,[int][Math]::Round($panelHeight * 0.22)))
        $logTitleTop = 0
        $logTop = 0
        $logTargetHeight = 0
        if($script:LogVisible){
            $logTargetHeight=[Math]::Max(52,[Math]::Min(130,[int]($panelHeight*0.20)))
            # v0.3.53: with the log expanded on a SHORT panel the old floor
            # (preview >= 80 px) let the preview run UNDER the file list.
            # Shrink the log first (min 32), then the file list (min 40), so
            # every top/bottom edge stays clear of the next control.
            $sgFit=$panelHeight-86-$fileHeight-137
            if($sgFit -lt 52){
                $fileHeight=[Math]::Max(40,$fileHeight-(52-$sgFit))
                $sgFit=$panelHeight-86-$fileHeight-137
            }
            if($sgFit -lt 32){ $sgFit=32 }
            $logTargetHeight=[Math]::Max(32,[Math]::Min($logTargetHeight,$sgFit))
            $logTop=$panelHeight-16-$logTargetHeight
            $logTitleTop=$logTop-27
            $listTop=$logTitleTop-17-$fileHeight
            $filesTop=$listTop-26
            $previewHeight=[Math]::Max(80,$filesTop-57)
        } else {
            $previewHeight=[Math]::Max(80,$panelHeight-42-15-26-$fileHeight-17-27-16)
            $filesTop=42+$previewHeight+15
            $listTop=$filesTop+26
            $logTitleTop=$listTop+$fileHeight+17
            $logTop=$logTitleTop+27
        }
        $preview.Location = New-Object System.Drawing.Point(16,42)
        $preview.Size = New-Object System.Drawing.Size([Math]::Max(100,$right.ClientSize.Width - 32),$previewHeight)
        $filesTitle.Location = New-Object System.Drawing.Point(16,$filesTop)
        $fileList.Location = New-Object System.Drawing.Point(16,$listTop)
        $fileList.Size = New-Object System.Drawing.Size([Math]::Max(100,$right.ClientSize.Width - 32),$fileHeight)
        # The toggle button IS the header in both states - clicking it
        # again collapses the log. (The old layout hid the toggle while
        # expanded and showed only the static title label, which had no
        # click handler - the log could not be minimized again.)
        $logToggle.Location = New-Object System.Drawing.Point(16,$logTitleTop)
        $logToggle.Visible = $true
        $log.Visible = $script:LogVisible
        if ($script:LogVisible) {
            $log.Location = New-Object System.Drawing.Point(16,$logTop)
            $log.Size = New-Object System.Drawing.Size([Math]::Max(100,$right.ClientSize.Width - 32),$logTargetHeight)
        }
    }
    $script:LogVisible = $false
    Update-SgRightLayout
    try { $f.Refresh() } catch {}
    # No GetNewClosure here: closures run in a module scope that cannot see
    # functions defined inside Show-GeneratorWindow (caused a
    # CommandNotFoundException crash on show/resize in v0.1.19).
    # v0.3.47: no separate right.Resize handler. Update-SgWorkspaceLayout sizes
    # both panels and calls Update-SgRightLayout once at the end; the old
    # handler ran the same layout a second time during every resize.
    $tip.SetToolTip($logToggle,'Show or hide the generation log.')
    $tip.SetToolTip($preview,'Preview of the selected generated image.')
    $tip.SetToolTip($fileList,'Images you generated. Left-click to preview; right-click for info and delete options.')

    # Main workspace: a readable editor column and a preview that receives
    # spare width, instead of a fixed 600 px column and a squeezed preview.
    $res.DropDownWidth=310
    $style.DropDownWidth=240
    $speedCombo.DropDownWidth=230
    $speedHint.Text='Exact keeps full size and quality. Faster modes make smaller drafts and enlarge them.'
    $filesTitle.Text='Generated images'
$fileList.HorizontalScrollbar=$true
    $fileList.IntegralHeight=$false
    $fileList.BorderStyle='FixedSingle'
    $negBtn.Text='Settings...'
    foreach($button in @($generate,$cancel,$btnPause,$btnSkip,$openOut)) { $button.Height=27 }
    $generate.Width=110
    # (stale fixed Left assignments removed - Qwen audit finding 8: they
    # contradicted the flow layout and made the row visibly re-flow at
    # startup; Update-SgLeftActionLayout owns positions now.)
    $generate.FlatAppearance.BorderSize=0
    $tip.SetToolTip($btnPause,'Pause the current render without losing progress; resume when ready.')
    # v0.3.52 (ROOT CAUSE of 'no History button', found via BUTTON DIAG log):
    # this used to force the History code button INVISIBLE right before the
    # window showed - a leftover from v0.3.46 when the button sat at x=411
    # UNDER the Recent combo and was hidden instead of moved. The button was
    # built correctly every time and then switched off here. It now lives on
    # the second row and stays visible (fastcheck fixH3b guards this).
    $tabOrder=@($prompt,$historyPick,$paste,$negBtn,$style,$res,$wBox,$hBox,$steps,$cfg,$cfgHelp,$count,$seed,$speedCombo,$layoutBtn,$generate,$cancel,$btnPause,$btnSkip,$openOut,$alphaCutBtn)
    for($i=0;$i -lt $tabOrder.Count;$i++){ $tabOrder[$i].TabIndex=$i }
    foreach($entry in @(@($prompt,'Image prompt'),@($historyPick,'Recent prompts'),@($style,'Visual style'),@($res,'Resolution preset'),@($wBox,'Width in pixels'),@($hBox,'Height in pixels'),@($steps,'Steps'),@($cfg,'CFG scale'),@($count,'Number of images'),@($seed,'Seed'),@($speedCombo,'Render quality'))) {
        $entry[0].AccessibleName=$entry[1]
    }
    $preview.Add_Paint({ param($sender,$e)
        if($null -eq $sender.Image){
            $brush=New-Object System.Drawing.SolidBrush($cMuted)
            $fmt=New-Object System.Drawing.StringFormat
            $fmt.Alignment='Center'; $fmt.LineAlignment='Center'
            $bounds=New-Object System.Drawing.RectangleF(16,16,([Math]::Max(1,$sender.Width-32)),([Math]::Max(1,$sender.Height-32)))
            $e.Graphics.DrawString('Select a generated image to preview',$sender.Font,$brush,$bounds,$fmt)
            $fmt.Dispose(); $brush.Dispose()
        }
    }.GetNewClosure())
    # The form is intentionally hidden until its first layout is ready;
    # Visible therefore reflects parent visibility here, not each control's
    # configured state. Hidden state-holder controls stay at the origin.
    # v0.3.47 (user: 'generate and the ones below flicker, layout/cut ghost'):
    # the elastic list used to include Generate/Layout/Open/Cut and the action
    # row because they were DECLARED at y>=134 before the first layout. Every
    # resize then moved them down by $promptExtra and immediately pinned them
    # back - a visible round-trip that left ghost pixels near the window
    # bottom. Only controls that are NOT explicitly positioned below belong
    # in the flow.
    $fixedLeftFlow=@($generate,$layoutBtn,$layoutClear,$openOut,$alphaCutBtn,$cancel,$btnPause,$btnSkip,$status,$prog)
    # v0.3.49 (audit): the elastic row baseline is remembered PER CONTROL.
    # The old code captured the whole list once, at build time: a control
    # created later never joined the flow, so it stayed at its old y while
    # the rows below it moved - another source of the overlapping mess.
    $script:SgElasticBase=@{}
    function Get-SgElasticLeftControls {
        $out=@()
        foreach($ctrl in @($left.Controls)){
            if($fixedLeftFlow -contains $ctrl){ continue }
            if(-not $script:SgElasticBase.ContainsKey($ctrl)){
                $b=[int]$ctrl.Top
                if($b -lt 134){ $b=-1 }
                $script:SgElasticBase[$ctrl]=$b
            }
            $base=[int]$script:SgElasticBase[$ctrl]
            if($base -lt 0){ continue }
            $out += [pscustomobject]@{Control=$ctrl;Top=$base}
        }
        return $out
    }
    function Get-SgPromptExtra([int]$PanelHeight) {
        # v0.3.52 (user: 'when smallest window, half of the progress bar is
        # eaten'): the floor was -16, which stopped the compression at panel
        # height 426 - but the MinimumSize window can go down to panel 395,
        # so the status line and progress bar hung past the panel edge and
        # were clipped. -47 tracks the design row (86 above the panel bottom)
        # all the way down to the minimum window; the prompt box compresses
        # to about two lines there, and Update-SgLeftActionLayout clamps the
        # row as a backstop for even shorter panels.
        return [Math]::Max(-47, ($PanelHeight - 442))
    }
    # v0.3.49 (audit): ONE layout at a time. A resize event can arrive
    # while the layout is still running; the nested pass only fought itself
    # and left half-moved controls behind.
    $script:SgLayoutBusy=$false
    function Update-SgWorkspaceLayout {
        if($f.ClientSize.Width -le 0){return}
        if($script:SgLayoutBusy){return}
        if($f.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized){return}
        $script:SgLayoutBusy=$true
        # v0.3.47 (user: 'when resize vertically, generate and the ones below
        # flickers a lot, layout and cut background ghosting almost at the end
        # of the window'): one buffered pass. Without SuspendLayout every moved
        # control repainted itself (and its old position) immediately, and the
        # separate form Invalidate painted the pre-layout state first.
        $layoutSuspended=$false
        try {
            try {
                $f.SuspendLayout()
                $left.SuspendLayout()
                $right.SuspendLayout()
                $layoutSuspended=$true
            } catch {}
            $gap=14; $margin=16
            # v0.3.47: BringToFront on every Resize forced a z-order/repaint pass
            # even when the header was already in front (busy cursor during
            # maximize/restore). Only re-order when it actually is not front.
            if($f.Controls.GetChildIndex($head) -ne 0){ $head.BringToFront() }
            # v0.3.49 (audit): the panels always start under the docked header.
            # The old 'maximized AND taller than 1000 px' special case was a
            # magic constant: it put the panels 8 px lower on a 4K screen and
            # in the normal place on every other one.
            $top=$head.Bottom+10
            $clientW=[int]$f.ClientSize.Width
            $fullWidth=[Math]::Max(320,$clientW-(2*$margin))
            $usableWidth=[Math]::Max(320,$fullWidth-$gap)
            # The editor column has a HARD content minimum: prompt 360 + gap +
            # the button stack 150 (Generate/Layout/Open/Cut). The old code
            # could shrink it below that (the 'usableWidth-232' cap), and the
            # stack then hung outside the panel and overlapped the rows under
            # it - the overlapping mess.
            $leftMin=552
            $rightMin=220
            $panelHeight=[Math]::Max(320,$f.ClientSize.Height-$top-12)
            if($usableWidth -ge ($leftMin+$rightMin)){
                $columnWidth=[Math]::Max($leftMin,[Math]::Min(660,[int]($usableWidth*0.58)))
                $columnWidth=[Math]::Max($leftMin,[Math]::Min($columnWidth,$usableWidth-$rightMin))
                $left.SetBounds($margin,$top,$columnWidth,$panelHeight)
                $rightX=$left.Right+$gap
                $right.SetBounds($rightX,$top,[Math]::Max($rightMin,($clientW-$rightX-$margin)),$panelHeight)
            } else {
                # Too narrow for two columns: the preview panel moves UNDER the
                # editor instead of being squeezed until things overlap.
                $leftHeight=[Math]::Max(320,[int]($panelHeight*0.62))
                $left.SetBounds($margin,$top,$fullWidth,$leftHeight)
                $rightTop=$left.Bottom+$gap
                $right.SetBounds($margin,$rightTop,$fullWidth,[Math]::Max(160,$f.ClientSize.Height-$rightTop-12))
            }
            # The main workspace is laid out explicitly below. AutoScroll on the
            # left panel created a distracting blank scrollbar at minimum size,
            # because hidden state-holder controls extend beyond the visible form.
            $left.AutoScroll=$false
            $right.AutoScroll=$false
            $innerWidth=$left.ClientSize.Width-36
            # v0.3.46 (user): the prompt WIDTH stays FIXED at 360; its HEIGHT
            # follows promptExtra so the rows below keep their 4px gap. Compact
            # windows shrink it, taller windows grow it; Generate/Layout/Open/
            # Cut stay pinned in the stack beside it.
            $promptExtra=Get-SgPromptExtra ([int]$left.ClientSize.Height)
            # v0.3.49 (user: 'i wanted the prompt box to only be like 3 or 4
            # lines deep, not full screen when maximized'): the prompt keeps a
            # normal depth in a TALL window. The extra height belongs to the
            # preview, not to the text box - a maximized window used to push
            # the prompt over the whole column.
            if($promptExtra -gt 24){ $promptExtra = 24 }
            $elasticLeftControls=Get-SgElasticLeftControls
            foreach($entry in $elasticLeftControls){
                $newTop=$entry.Top+$promptExtra
                if($entry.Control.Top -ne $newTop){ $entry.Control.Top=$newTop }
            }
            # v0.3.46 fix (user: 'when i adjust window, generate moves too...'
            # + 'settings and active options overlapped by prompt'): the stack
            # is PINNED at x=384 - it fits the minimum 552px panel exactly
            # (384+150+18=552) and NEVER re-aligns on resize. And in compact
            # mode (short window) the prompt compresses in HEIGHT again, so its
            # bottom keeps the 4px gap above 'Settings...' / 'Active options...'
            # (those rows shift up uniformly); the prompt's WIDTH stays 360.
            # v0.3.46 (user: 'next to skip, there is an X, sure we want that
            # there?'): the layout-clear x now sits beside its OWN Layout
            # button in the stack (Layout 126px + 4px gap + x 20px = 150).
            $promptHeight=96+$promptExtra
            if($prompt.Height -ne $promptHeight){ $prompt.Height=$promptHeight }
            $stackW=150
            $generate.SetBounds(384,34,$stackW,27)
            $layoutBtn.SetBounds(384,72,126,27)
            $layoutClear.SetBounds(514,72,20,27)
            $openOut.SetBounds(384,105,$stackW,27)
            $alphaCutBtn.SetBounds(384,138,$stackW,27)
            # v0.3.46 (user: 'the paste will move a bit when resizing window'):
            # the top row used to be the only fluid part of the left panel -
            # Paste right-aligned to the window edge (and jumped 274px at
            # startup: declared at 517, realigned to 791 on Shown). The row is
            # now STATIC like every other left-panel control: Prompt caption,
            # Recent label + combo and Paste all keep their declared positions
            # at any window size; nothing re-flows.
            $style.Width=230
            $speedCombo.Width=[Math]::Min(260,$innerWidth-270)
            $speedHint.Left=$speedCombo.Right+14
            $speedHint.Width=[Math]::Max(100,$left.ClientSize.Width-$speedHint.Left-18)
            $status.Width=$innerWidth; $prog.Width=$innerWidth
            Update-SgLeftActionLayout $promptExtra
            Update-SgRightLayout
        } finally {
            $script:SgLayoutBusy=$false
            if($layoutSuspended){
                try { $right.ResumeLayout($false) } catch {}
                try { $left.ResumeLayout($false) } catch {}
                try { $f.ResumeLayout($false) } catch {}
                # Paint once, after every control is in its final place.
                try { $f.Invalidate() } catch {}
            }
        }
    }
    $f.Add_Resize({ Update-SgWorkspaceLayout })
    # v0.3.49: the launchers start the console minimized (a hidden console
    # would hide this window as well - Windows treats a console app's windows
    # as owned by the console window). Windows applies that start-up show
    # state to the FIRST window the process shows, which is this one - so
    # without this line Sootglass itself comes up minimized. Force Normal.
    $f.Add_Shown({ try { if($f.WindowState -ne [System.Windows.Forms.FormWindowState]::Normal){ $f.WindowState=[System.Windows.Forms.FormWindowState]::Normal } } catch {}; Update-SgWorkspaceLayout })

    # --- Timer + Process generation worker (no BackgroundWorker) ---
    $script:GenState = @{
        IsRunning = $false
        Process = $null
        Timer = $null
        Job = $null
        Results = $null
        Capture = $null
        CaptureRunners = @()
        CaptureAsync = @()
        CancelRequested = $false
        VramHintShown = $false
        CurrentFile = $null
        CurrentImageIndex = 0
        CurrentImageSeed = 0
        LastErrorSummary = ''
        LastStdout = ''
        LastStderr = ''
        LastExitCode = $null
        LastReport = ''
        # v0.3.6 live preview: temp folder the engine writes step previews
        # into, the newest file already shown, and the preview PictureBox.
        PreviewDir = $null
        PreviewLast = $null
        PreviewBox = $null
        ImageStartedAt = $null
        ImageDurations = New-Object System.Collections.ArrayList
        # v0.3.45: per-image engine timing, keyed by 1-based batch index:
        # SamplingSec (engine stdout 'sampling completed, taking X s') and
        # WallSec (ImageStartedAt -> process exit). One process renders
        # exactly one image, but a sidecar for an earlier image may be
        # written while a LATER run is already streaming (live overlap), so
        # the values are stored per index instead of as one 'last' value.
        ImageTimings = @{}
        ImageProgress = 0
        StepNum = 0
        StepDen = 0
        JobStartedAt = $null
        # Power meter state (v0.1.87): sampling cadence, integrated joules
        # for the CURRENT job, and the last reading for the display.
        PowerSmi = $null
        PowerEstimateW = 250.0
        PowerLastSample = $null
        PowerLastW = 250.0
        PowerLastMeasured = $false
        PowerJoules = 0.0
        PowerMeasuredJoules = 0.0
        PowerSeconds = 0.0
        # Pause/Resume (v0.1.91): the engine process is frozen mid-batch with
        # ntdll NtSuspendProcess. PausedAt anchors the paused span so elapsed
        # times, the ETA and the power meter exclude it on resume.
        Paused = $false
        PausedAt = $null
        PausedTotalSec = 0.0
    }
    # v0.3.6: the live preview replaces the picture in the existing Output
    # preview pane while a batch runs; keep a reference for the progress tick.
    $script:GenState.PreviewBox = $preview
    # Session energy totals (v0.1.87): in-memory, reset at every app start.
    $script:SessionEnergy = New-SgEnergyBucket

    # Pause/Resume (v0.1.91): freeze the engine process mid-batch with ntdll's
    # NtSuspendProcess and continue later with NtResumeProcess. In-flight GPU
    # work finishes before the freeze takes effect; no new work starts until
    # the process is resumed. VRAM stays allocated while paused.
    if (-not ('Sg.ProcCtl' -as [type])) {
        try {
            Add-Type -Namespace Sg -Name ProcCtl -MemberDefinition '[DllImport("ntdll.dll")] public static extern uint NtSuspendProcess(IntPtr handle);[DllImport("ntdll.dll")] public static extern uint NtResumeProcess(IntPtr handle);' | Out-Null
        } catch {}
    }
    function Suspend-SgProcess {
        param($Process)
        if ($null -eq $Process) { return $false }
        try { if ($Process.HasExited) { return $false } } catch { return $false }
        if (-not ('Sg.ProcCtl' -as [type])) { return $false }
        try {
            $rc = [Sg.ProcCtl]::NtSuspendProcess($Process.Handle)
            return ($rc -eq 0)
        } catch { return $false }
    }
    function Resume-SgProcess {
        param($Process)
        if ($null -eq $Process) { return $false }
        try { if ($Process.HasExited) { return $false } } catch { return $false }
        if (-not ('Sg.ProcCtl' -as [type])) { return $false }
        try {
            $rc = [Sg.ProcCtl]::NtResumeProcess($Process.Handle)
            return ($rc -eq 0)
        } catch { return $false }
    }

    function Stop-SgGen {
        # This only stops processes and the timer. The cancel flag itself is set
        # by the Cancel button / window close, so normal completion can still
        # continue a queued run (benchmark).
        if ($null -ne $script:GenState.Timer) {
            try { $script:GenState.Timer.Stop() } catch {}
            try { $script:GenState.Timer.Dispose() } catch {}
            $script:GenState.Timer = $null
        }
        if ($null -ne $script:GenState.Process) {
            try {
                if (-not $script:GenState.Process.HasExited) {
                    $processId = $script:GenState.Process.Id
                    $taskkill = Join-Path $env:WINDIR 'System32\taskkill.exe'
                    if (Test-Path -LiteralPath $taskkill -PathType Leaf) {
                        try { Start-Process -FilePath $taskkill -ArgumentList @('/PID',[string]$processId,'/T','/F') -WindowStyle Hidden -Wait | Out-Null } catch {}
                    }
                    if (-not $script:GenState.Process.HasExited) { $script:GenState.Process.Kill() }
                    [void]$script:GenState.Process.WaitForExit(4000)
                }
            } catch {}
            try { $script:GenState.Process.Dispose() } catch {}
            $script:GenState.Process = $null
        }
        foreach($runner in @($script:GenState.CaptureRunners)) {
            # Each stream reader ends once its pipe closes; Stop() cuts it
            # loose if the engine was killed before the reader could finish.
            try { $runner.Stop() } catch {}
            try { $runner.Dispose() } catch {}
        }
        $script:GenState.CaptureRunners = @()
        $script:GenState.CaptureAsync = @()
        $script:GenState.IsRunning = $false
        $script:ActiveProcess = $null
    }

    
    function Get-SgAnonymisedPath([string]$Path) {
        if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
        try {
            $full = [System.IO.Path]::GetFullPath($Path)
            # v0.3.53: compare WITH a trailing separator, so a sibling folder
            # like <AppRoot>Other is not mistaken for a path inside AppRoot.
            $root = [System.IO.Path]::GetFullPath($script:AppRoot).TrimEnd('\') + [System.IO.Path]::DirectorySeparatorChar
            if ($full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
                $rel = $full.Substring($root.Length).TrimStart('\', '/')
                return '<AppRoot>\' + $rel
            }
        } catch {}
        # Fall back to filename only for privacy
        return [System.IO.Path]::GetFileName($Path)
    }

    function Build-SgErrorReport {
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add('Sootglass Studio - Error / Diagnostic Report')
        $lines.Add(('Generated: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
        $lines.Add(('Script: ' + (Get-SgAnonymisedPath $PSCommandPath)))
        $lines.Add(('AppRoot: <AppRoot>'))
        $lines.Add('')
        $lines.Add('--- Settings ---')
        $lines.Add(('Backend: ' + [string]$script:Settings.Backend))
        $lines.Add(('Engine: ' + (Get-SgAnonymisedPath ([string]$script:Settings.EnginePath))))
        $lines.Add(('Diffusion model: ' + (Get-SgAnonymisedPath ([string]$script:Settings.DiffusionModelPath))))
        $lines.Add(('LLM: ' + (Get-SgAnonymisedPath ([string]$script:Settings.LlmPath))))
        $lines.Add(('VAE: ' + (Get-SgAnonymisedPath ([string]$script:Settings.VaePath))))
        $lines.Add(('Tokenizer: ' + (Get-SgAnonymisedPath ([string]$script:Settings.TokenizerPath))))
        $lines.Add(('Output folder: ' + (Get-SgAnonymisedPath ([string]$script:Settings.OutputPath))))
        $lines.Add(('Default size: {0} x {1}' -f $script:Settings.Width, $script:Settings.Height))
        $lines.Add(('Steps: {0}  CFG: {1}  Seed: {2}' -f $script:Settings.Steps, $script:Settings.CfgScale, $script:Settings.Seed))
        $lines.Add('')
        $lines.Add('--- Last generation state ---')
        $st = $script:GenState
        $lines.Add(('IsRunning: ' + $st.IsRunning))
        $lines.Add(('CancelRequested: ' + $st.CancelRequested))
        $lines.Add(('Current image: ' + [int]$st.CurrentImageIndex))
        if ($null -ne $st.LastExitCode) { $lines.Add(('Last exit code: ' + $st.LastExitCode)) }
        if ($st.LastErrorSummary) { $lines.Add(('Last error summary: ' + $st.LastErrorSummary)) }
        if ($st.Job) {
            $j = $st.Job
            $lines.Add(('Job size: {0} x {1}, steps {2}, cfg {3}, count {4}, seed base {5}' -f $j.Width, $j.Height, $j.Steps, $j.Cfg, $j.Count, $j.Seed))
            $lines.Add(('Weight placement: engine auto-fit (GPU, then RAM, then disk as needed)'))
            # Prompt intentionally omitted from error reports for privacy
        }
        # v0.3.53: redact prompts the same way as the log tail - the raw
        # engine output can contain the -p/-n command line and echoed prompt
        # text, but the report promises 'prompts are omitted'.
        function Redact-SgReportText([string]$Text) {
            if (-not $Text) { return $Text }
            $t = $Text -replace '(-p ")[^"]*(")', '$1[PROMPT REDACTED]$2'
            $t = $t -replace '(-n ")[^"]*(")', '$1[NEGATIVE REDACTED]$2'
            try {
                $j = $st.Job
                if ($j) {
                    foreach ($secret in @([string]$j.Prompt, [string]$j.NegativePrompt, [string]$j.Pass2Prompt)) {
                        if ($secret.Length -ge 8) { $t = $t.Replace($secret, '[PROMPT REDACTED]') }
                    }
                }
            } catch {}
            return $t
        }
        $lines.Add('')
        $lines.Add('--- Last STDOUT ---')
        if ($st.LastStdout) { $lines.Add((Redact-SgReportText ([string]$st.LastStdout))) } else { $lines.Add('(empty)') }
        $lines.Add('')
        $lines.Add('--- Last STDERR ---')
        if ($st.LastStderr) { $lines.Add((Redact-SgReportText ([string]$st.LastStderr))) } else { $lines.Add('(empty)') }
        $lines.Add('')
        $lines.Add('--- Recent log text (tail) ---')
        try {
            if ($log -and $log.Text) {
                $tail = $log.Text
                if ($tail.Length -gt 4000) { $tail = $tail.Substring($tail.Length - 4000) }
                # v0.3.45: the log may contain the engine command line (prompts
                # included) - scrub the -p/-n values so the report keeps its
                # 'prompts are omitted' promise.
                $tail = $tail -replace '(-p ")[^"]*(")', '$1[PROMPT REDACTED]$2'
                $tail = $tail -replace '(-n ")[^"]*(")', '$1[NEGATIVE REDACTED]$2'
                try {
                    $j = $st.Job
                    if ($j) { foreach ($secret in @([string]$j.Prompt, [string]$j.NegativePrompt, [string]$j.Pass2Prompt)) { if ($secret.Length -ge 8) { $tail = $tail.Replace($secret, '[PROMPT REDACTED]') } } }
                } catch {}
                $lines.Add($tail)
            } else { $lines.Add('(log empty)') }
        } catch { $lines.Add('(could not read log)') }
        $lines.Add('')
        $lines.Add('--- End of report ---')
        $lines.Add('Paste this report into ChatGPT, Grok, or another AI coding assistant and ask it to diagnose the error and suggest a fix for this PowerShell script. Personal folder paths are anonymised and prompts are omitted.')
        return ($lines -join "`r`n")
    }

    function Copy-SgErrorReport {
        try {
            $report = Build-SgErrorReport
            $script:GenState.LastReport = $report
            [System.Windows.Forms.Clipboard]::SetText($report)
            $status.Text = 'Error report copied to clipboard (paths anonymised)'
            # Local only by design: the report is copied and saved, never sent
            # anywhere (Sootglass has no report server, and nothing leaves this PC).
            $savedName = ''
            try {
                $logDir = Join-Path $script:AppRoot 'logs'
                if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
                $reportFile = Join-Path $logDir ('error-report-' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.txt')
                $report | Set-Content -LiteralPath $reportFile -Encoding UTF8
                $savedName = Split-Path -Leaf $reportFile
                $status.Text = "Error report copied + saved to logs\$savedName (nothing is sent online)"
            } catch { $status.Text = 'Error report copied to clipboard (paths anonymised)' }
            [System.Windows.Forms.MessageBox]::Show(("The anonymised error report is now on the clipboard and saved as logs\$savedName. Nothing is sent over the internet - the report stays on this computer.`r`n`r`nPaste it into an AI assistant (or send it to the developer) if you want help diagnosing the problem."),'Error report',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } catch {
            [System.Windows.Forms.MessageBox]::Show(('Could not build/copy report: ' + $_.Exception.Message), 'Error report') | Out-Null
        }
    }

    function Format-SgDuration([double]$Seconds) {
        if ($Seconds -lt 0) { $Seconds = 0 }
        $span = [TimeSpan]::FromSeconds([Math]::Min([int]::MaxValue, [Math]::Ceiling($Seconds)))
        if ($span.TotalHours -ge 1) { return $span.ToString('h\:mm\:ss') }
        return $span.ToString('m\:ss')
    }

    # Fixed-width time for the status line (h:mm:ss ALWAYS): the numbers stay
    # in place while they grow (user: the line changing length is hard to read).
    function Format-SgFixedTime([double]$Seconds) {
        if ($Seconds -lt 0) { $Seconds = 0 }
        $span = [TimeSpan]::FromSeconds([Math]::Min([int]::MaxValue, [Math]::Ceiling($Seconds)))
        return $span.ToString('h\:mm\:ss')
    }

    function Update-SgPowerSampling {
        # Samples the GPU power draw while the engine runs and integrates it
        # over time (joules) - the basis for the watt display and the
        # cumulative energy ledger (session / day / all time). MEASURED via
        # nvidia-smi when present; otherwise the TDP-based estimate. Called
        # every 400 ms tick; samples at most ~1x per second (nvidia-smi
        # costs tens of milliseconds per call, a 400 ms cadence would eat
        # real CPU). The interval BETWEEN samples is integrated with the
        # previous reading, so no wall time is lost between samples.
        $st = $script:GenState
        if ($null -eq $st.Process -or $st.Process.HasExited) { return }
        $now = Get-Date
        $dt = 0.0
        if ($null -ne $st.PowerLastSample) { $dt = ($now - $st.PowerLastSample).TotalSeconds }
        if ($dt -lt 0.8) { return }
        # Integration for the interval since the LAST sample uses that
        # sample's reading (constant-draw assumption between samples).
        if ($dt -gt 60.0) { $dt = 60.0 }   # stall / resume / hibernate protection
        $st.PowerSeconds = [double]$st.PowerSeconds + $dt
        $st.PowerJoules = [double]$st.PowerJoules + ([double]$st.PowerLastW * $dt)
        if ([bool]$st.PowerLastMeasured) { $st.PowerMeasuredJoules = [double]$st.PowerMeasuredJoules + ([double]$st.PowerLastW * $dt) }
        # New reading for the NEXT interval + the live display.
        $w = $null; $measured = $false
        if ($st.PowerSmi) {
            # v0.3.53: this runs ~1x/s on the UI thread during generation. The
            # plain '& nvidia-smi' had NO timeout - a hung driver froze the
            # whole window. Start-Process + 3 s kill-timeout keeps the tick
            # alive; a dead reading just falls back to the estimate.
            try {
                $smi = New-Object System.Diagnostics.ProcessStartInfo
                $smi.FileName = $st.PowerSmi
                $smi.Arguments = '--query-gpu=power.draw --format=csv,noheader,nounits'
                $smi.UseShellExecute = $false
                $smi.CreateNoWindow = $true
                $smi.RedirectStandardOutput = $true
                $smi.RedirectStandardError = $true
                $smiProc = New-Object System.Diagnostics.Process
                $smiProc.StartInfo = $smi
                if ($smiProc.Start()) {
                    $smiTask = $smiProc.StandardOutput.ReadToEndAsync()
                    if (-not $smiProc.WaitForExit(3000)) {
                        try { $smiProc.Kill() } catch {}
                    } else {
                        foreach ($ol in @(([string]$smiTask.Result) -split "`r?`n")) { $w = Parse-SgPowerCsvLine ([string]$ol); if ($null -ne $w) { break } }
                        if ($null -ne $w) { $measured = $true }
                    }
                }
                try { $smiProc.Dispose() } catch {}
            } catch { $w = $null }
        }
        if ($null -eq $w) { $w = [double]$st.PowerEstimateW; $measured = $false }
        $st.PowerLastSample = $now
        $st.PowerLastW = $w
        $st.PowerLastMeasured = $measured
    }

    # v0.3.6: show the engine's newest step preview in the Output preview
    # pane. Called from Update-SgLiveProgress on every 400 ms tick. The
    # engine (moss_image proj previews) rewrites one small PNG every 4 steps;
    # we copy it unlocked so the engine never sees a file lock.
    function Update-SgLivePreview {
        $st = $script:GenState
        if ([string]$script:Settings.LivePreview -ne '1') { return }
        if (-not $st.PreviewDir -or -not (Test-Path -LiteralPath $st.PreviewDir)) { return }
        $pb = $st.PreviewBox
        if ($null -eq $pb -or $pb.IsDisposed) { return }
        $newest = $null
        try {
            $newest = Get-ChildItem -LiteralPath $st.PreviewDir -Filter '*.png' -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
        } catch {}
        if ($null -eq $newest) { return }
        $full = $newest.FullName
        if ($full -eq [string]$st.PreviewLast) { return }
        $img = Copy-SgImageUnlocked $full
        if ($null -eq $img) { return }
        $st.PreviewLast = $full
        try { $old = $pb.Image; $pb.Image = $img; if ($old) { $old.Dispose() } } catch {}
    }

    function Update-SgLiveProgress {
        $st = $script:GenState
        if (-not $st.IsRunning -or $null -eq $st.Process -or $st.Process.HasExited) { return }
        Update-SgLivePreview
        Update-SgPowerSampling
        if ($null -eq $st.Capture) { return }
        $elapsed = 0.0
        if ($st.JobStartedAt) { $elapsed = [Math]::Max(0, ((Get-Date) - $st.JobStartedAt).TotalSeconds) }
        $combined = ([string]$st.Capture.Out) + "`n" + ([string]$st.Capture.Err)
        # Per-image runs (v0.3.9): each run renders ONE image and saves it
        # immediately. Older comment kept for history: the engine defers all
        # saves to the end of a MULTI-image batch, which is why Sootglass now
        # runs one process per image.
        $saveMatches = [regex]::Matches($combined, '(?i)save result image\s+(\d+)')
        $completedCount = 0
        foreach ($sm in $saveMatches) { $completedCount = [Math]::Max($completedCount, ([int]$sm.Groups[1].Value + 1)) }
        # BUG (user report, batch stuck at '1 of 2'): this engine commit DEFERS
        # all file saves to the END of the batch - the 'save result image N'
        # lines arrive together when everything is done, so save lines can
        # never drive mid-batch progress. The engine DOES stream one sampling
        # bar line per image sequentially (each line ends in it/s or s/it),
        # so count COMPLETED PASSES: a bar line whose last bar reached its
        # denominator = one finished image. The image rendering right now is
        # the next one. Take whichever signal knows more (older engines also
        # printed per-image save lines as they went).
        $passCount = 0
        $passCompleted = 0
        $lastBarStart = -1
        $scanOff = 0
        foreach ($pline in ($combined -split "`n")) {
            $pBars = [regex]::Matches($pline, '(?i)\|\s*(\d{1,5})\s*/\s*(\d{1,5})\s*-\s*[^|\r\n]*?(it/s|s/it)')
            if ($pBars.Count -gt 0) {
                $passCount++
                $lastBarStart = $scanOff
                $pLast = $pBars[$pBars.Count - 1]
                if (([int]$pLast.Groups[2].Value -gt 0) -and ([int]$pLast.Groups[1].Value -ge [int]$pLast.Groups[2].Value)) { $passCompleted++ }
            }
            $scanOff += $pline.Length + 1
        }
        if ($passCompleted -gt $completedCount) { $completedCount = $passCompleted }
        # v0.3.9: one engine run per image - the run's stdout only knows about
        # the CURRENT image (this run's pass), so the batch-wide index is
        # $st.BatchIndex and the seed is the run's own sequential seed.
        $thisImage = [int]$st.BatchIndex
        $st.CurrentImageIndex = $thisImage
        $st.CurrentImageSeed = [long]$st.Job.Seed + ($thisImage - 1)
        $imageElapsed = 0.0
        if ($st.ImageStartedAt) { $imageElapsed = [Math]::Max(0, ((Get-Date) - $st.ImageStartedAt).TotalSeconds) }
        $engineProgress = $null
        $st.StepNum = 0; $st.StepDen = 0
        # Only look at output of the image that is rendering right now: older
        # lines of a batch keep their final 'N/N' bar and would fake 100%, and
        # their 'decoded' lines would fake 'saving...'. Window = from the start
        # of the LAST sampling bar line (the current pass) to the end - that
        # keeps this pass's own bars, decoding and save line, and excludes
        # every earlier pass of the batch.
        $progressWindow = $combined
        if ($lastBarStart -ge 0) { $progressWindow = $combined.Substring($lastBarStart) }
        # LIVE COMPLETION OVERLAP (user: the resizer waited for the whole
        # batch - resizing is CPU work, generation is GPU work, so they can
        # run at the same time): an image counts as fully written when the
        # engine has logged its 'save result image N' line (N 0-based). Each
        # such image is upscaled + registered NOW while the engine keeps
        # rendering the rest.
        $maxDone = $completedCount
        try {
        if ($maxDone -gt 0) {
            # v0.3.46 2-PASS: during pass 1 of a two-pass image the file on
            # disk is an INTERMEDIATE (pass 2 overwrites the same slot). Live
            # pre-registration here would upscale+sidecar the intermediate,
            # mark the index complete, and suppress pass 2's real completion
            # (blocker from the DeepSeek audit) - so skip live completion for
            # a two-pass job until pass 2 (PassTwoActive) is the run.
            $liveHold = ($st.Job.Pass2Prompt -and $st.Job.InitMask2 -and -not $st.PassTwoActive)
            if ($liveHold) { $maxDone = 0 }
            for ($ci = 1; $ci -le $maxDone; $ci++) {
                if ($st.LiveCompletedImages -contains $ci) { continue }
                $liveSeed = [long]$st.Job.Seed + ($ci - 1)
                if (Complete-SgBatchImage -st $st -job $st.Job -i $ci -thisSeed $liveSeed -up $st.UpscaleTarget) { [void]$st.LiveCompletedImages.Add($ci) }
            }
        }
        } catch {}
        # A failure in the live path must never kill the progress tick - the
        # batch-end pass processes whatever is left anyway.
        # PRIMARY: the engine's sampling progress is a console bar, printed
        # carriage-return separated: '  |====>  | 1/4 - 1.37s/it'. It shows NO
        # percent sign and NO word 'steps' - the old regexes could never match
        # it, so the bar walked as marquee, % stayed 0 and ETA never computed.
        # Only bars ending in it/s or s/it are sampling steps - model-load and
        # VAE-decode bars use the same N/M shape but GB/s / MB/s units.
        $matches = [regex]::Matches($progressWindow, '(?im)\|\s*(\d{1,5})\s*/\s*(\d{1,5})\s*-\s*[^|\r\n]*?(it/s|s/it)')
        if ($matches.Count -gt 0) {
            $last = $matches[$matches.Count - 1]
            $numerator = [double]$last.Groups[1].Value; $denominator = [double]$last.Groups[2].Value
            if ($denominator -gt 0) { $engineProgress = [Math]::Max(0, [Math]::Min(100, [int](($numerator * 100) / $denominator))) }
            # Keep the raw step counter for the status line ('step 17/50').
            $st.StepNum = [int]$numerator; $st.StepDen = [int]$denominator
        }
        if ($null -eq $engineProgress) {
            # Textual step counters ('step 17/50', '17/50 steps') from other
            # engine builds that print them.
            $matches = [regex]::Matches($progressWindow, '(?im)(?:\bstep\s*[:#]?\s*(\d+)\s*/\s*(\d+)\b|\b(\d+)\s*/\s*(\d+)\s*steps?\b)')
            if ($matches.Count -gt 0) {
                $last = $matches[$matches.Count - 1]
                if ($last.Groups[1].Success) { $numerator = [double]$last.Groups[1].Value; $denominator = [double]$last.Groups[2].Value }
                else { $numerator = [double]$last.Groups[3].Value; $denominator = [double]$last.Groups[4].Value }
                if ($denominator -gt 0) { $engineProgress = [Math]::Max(0, [Math]::Min(100, [int](($numerator * 100) / $denominator))) }
                $st.StepNum = [int]$numerator; $st.StepDen = [int]$denominator
            }
        }
        if ($null -eq $engineProgress) {
            # Percent readouts as the last resort.
            $matches = [regex]::Matches($progressWindow, '(?im)\b(\d{1,3})\s*%')
            if ($matches.Count -gt 0) { $engineProgress = [Math]::Max(0, [Math]::Min(100, [int]$matches[$matches.Count - 1].Groups[1].Value)) }
        }
        if ($null -ne $engineProgress) { $st.ImageProgress = [int]$engineProgress }
        $job = $st.Job
        $currentImage = [Math]::Max(1, [int]$st.CurrentImageIndex)
        $overall = [int][Math]::Floor(((($currentImage - 1) * 100) + [int]$st.ImageProgress) / [Math]::Max(1, [int]$job.Count))
        $overall = [Math]::Max(0, [Math]::Min(99, $overall))
        # ETA is ALWAYS for the WHOLE batch (user: 'if i select to make 64
        # images, the eta should be when all pictures is done'): the rest of
        # the current image + every remaining image. The per-image total is
        # estimated from the live step progress, and blended with the average
        # time of the images already finished once they exist - history is
        # the steadier signal, the live estimate catches drift.
        $etaText = 'ETA calculating'
        $remaining = $null
        $imageEstimate = $null
        $avgDone = $null
        if ($st.ImageDurations.Count -gt 0) { $avgDone = (($st.ImageDurations | Measure-Object -Average).Average) }
        if ($null -ne $engineProgress -and $engineProgress -gt 0) {
            $imageEstimate = $imageElapsed * 100.0 / $engineProgress
            if ($null -ne $avgDone) { $imageEstimate = ($imageEstimate + $avgDone) / 2.0 }
        } elseif ($null -ne $avgDone) {
            $imageEstimate = $avgDone
        } elseif ($null -ne $st['PredictedPerImage']) {
            # Benchmark-store prediction: no live data yet (batch just started).
            $imageEstimate = [double]$st['PredictedPerImage']
        }
        if ($null -ne $imageEstimate) {
            $remaining = [Math]::Max(0, $imageEstimate - $imageElapsed) + ([Math]::Max(0, $job.Count - $currentImage) * $imageEstimate)
        }
        if ($null -ne $remaining) { $etaText = if ([int]$job.Count -gt 1) { "ETA ~$(Format-SgFixedTime $remaining) (all $($job.Count))" } else { "ETA ~$(Format-SgFixedTime $remaining)" } }
        # Refresh the ETA at most once per second (user: the constant jumping
        # on every 400 ms tick is distracting). The rest of the line keeps
        # updating on every tick; the held value keeps its fixed width.
        if ($etaText -ne 'ETA calculating') {
            $nowEta = Get-Date
            if ($null -eq $st.EtaShown -or $null -eq $st.EtaUpdatedAt -or (($nowEta - $st.EtaUpdatedAt).TotalSeconds -ge 1.0)) {
                $st.EtaShown = $etaText
                $st.EtaUpdatedAt = $nowEta
            }
            $etaText = $st.EtaShown
        }
        # After the last sampling step the engine still has to decode the
        # latent into pixels and save the file (several seconds at bigger
        # sizes, with no progress output of its own). Say so instead of
        # showing a frozen 99% - the user read that as a hang.
        $decIdx = $progressWindow.LastIndexOf('decoding')
        $decDoneIdx = $progressWindow.LastIndexOf('decoded')
        $saveIdx = $progressWindow.LastIndexOf('save result image')
        $decIdx = $progressWindow.LastIndexOf('decoding')
        $decDoneIdx = $progressWindow.LastIndexOf('decoded')
        $saveIdx = $progressWindow.LastIndexOf('save result image')
        $decodingNow = $false
        $savingNow = $false
        if ($saveIdx -ge 0) { $savingNow = $true }
        elseif ($decIdx -ge 0 -and ($decDoneIdx -lt 0 -or $decIdx -gt $decDoneIdx)) { $decodingNow = $true }
        elseif ($decDoneIdx -ge 0) { $savingNow = $true }
        # Fixed-width status line (user: keep the line length constant so
        # the numbers stay in place and it is easier to read): every number
        # is padded to a fixed width, the time is always h:mm:ss, the phase
        # text is padded to a fixed width and the font is monospace.
        $phase = if ($decodingNow) { 'decoding/saving...' }
                 elseif ($savingNow) { 'saving...' }
                 elseif ($st.StepDen -gt 0) { ('step {0,3}/{1,3}' -f [int]$st.StepNum, [int]$st.StepDen) }
                 elseif ($null -ne $engineProgress) { ('image {0,3}%' -f [int]$st.ImageProgress) }
                 else { 'warming up...' }
        # Live power draw: measured (nvidia-smi) or estimated (TDP) - shown
        # in the fixed-width status line while the engine runs.
        $powerText = ''
        if ($null -ne $st.PowerLastW -and [double]$st.PowerLastW -gt 0) {
            $powerText = ('| ~{0,3} W {1} ' -f [int][Math]::Round([double]$st.PowerLastW, 0), $(if ([bool]$st.PowerLastMeasured) { '(measured)' } else { '(estimate)' }))
        }
        $status.Text = ('Image {0,3}/{1,3} | {2,3}% | {3} | elapsed {4} | {5}{6}' -f $currentImage, [int]$job.Count, $overall, $phase.PadRight(17), (Format-SgFixedTime $elapsed), $etaText, $powerText)
        # Drive the progress bar from the step counter (same numbers as the
        # status text above; the old right-side numeric readout duplicated it
        # and is gone).
        $prog.Visible = $true
        if ($null -ne $engineProgress) {
            if ($prog.Style -ne 'Blocks') { $prog.Style = 'Blocks' }
            $prog.Value = [Math]::Max($prog.Minimum,[Math]::Min($prog.Maximum,$overall))
        }
    }


    function Complete-SgGen {
        param([string]$FinalStatus)
        Stop-SgGen
        $generate.Enabled = $true
        $cancel.Enabled = $false
        $btnPause.Enabled = $false; $btnPause.Text = '&Pause'
        $btnSkip.Enabled = $false
        $script:GenState.Paused = $false; $script:GenState.PausedAt = $null
        if ($FinalStatus) { $status.Text = $FinalStatus }
        if ($script:GenState.JobStartedAt) { $status.Text += " | total elapsed $(Format-SgDuration ((Get-Date) - $script:GenState.JobStartedAt).TotalSeconds)" }
        # v0.3.45 (user): the per-image speed used to vanish when the batch
        # ended - keep the average on the status line too.
        try {
            $genTimingOk=@($script:GenState.ImageTimings.Values | Where-Object { $_.SamplingSec -gt 0 })
            if($genTimingOk.Count -gt 0){
                $genAvgWall=($script:GenState.ImageTimings.Values | Measure-Object WallSec -Average).Average
                $genAvgIts=($genTimingOk | ForEach-Object { [int]$script:GenState.Job.Steps/[double]$_.SamplingSec } | Measure-Object -Average).Average
                $status.Text += (' | avg {0}s/image, ~{1} it/s' -f ([math]::Round($genAvgWall,1)),[math]::Round($genAvgIts,2))
            }
        } catch {}
        # v0.3.45: restore the user's selected image in the preview pane - the
        # live preview overwrote it with noisy step frames during the run.
        try {
            $selImg=[string]$fileList.SelectedItem
            if($selImg -and (Test-Path -LiteralPath $selImg -PathType Leaf)){
                $imgR=Copy-SgImageUnlocked $selImg
                if($imgR){
                    $pbR=$script:GenState.PreviewBox
                    if($pbR -and -not $pbR.IsDisposed){ $oldR=$pbR.Image; $pbR.Image=$imgR; if($oldR){$oldR.Dispose()} } else { $imgR.Dispose() }
                }
            }
            $script:GenState.PreviewLast=$null
        } catch {}
        # Progress bar: full on success, hidden on failures (a full bar next
        # to a failure message would be misleading).
        if ($FinalStatus -like 'Completed*') {
            $prog.Style = 'Blocks'
            $prog.Value = $prog.Maximum
            $prog.Visible = $true
        } else {
            $prog.Visible = $false
        }
    }

    function Start-SgBatchEngine {
        param([switch]$SameImage)
        # v0.3.9: ONE engine process per IMAGE (called again for each image of
        # a batch). Every image is saved the moment it is done, Skip is
        # possible, and Cancel keeps everything already saved. Weight
        # placement (GPU, RAM, disk) is decided by the engine's built-in
        # auto-fit, which works the same way for CUDA, Vulkan, SYCL and CPU builds.
        $st = $script:GenState
        $job = $st.Job
        $keepBatchPaused = [bool]$st.Paused

        # v0.3.9: ONE engine process per image (the engine defers all saves
        # to the end of a multi-image batch, so per-image runs are what make
        # each file appear immediately and make Skip possible). The model is
        # reloaded per image; seeds stay sequential (base + index - 1).
        # v0.3.46 FULL-SCENE 2-PASS: -SameImage re-runs the SAME image slot
        # (pass 2 fills the background scene from the pass-1 result).
        if(-not $SameImage){ $st.BatchIndex++; $st.PassOneWall = $null; $st.PassOneTiming = $null }
        $st.CurrentFile = [string]$st.OutputPattern

        $argsList = New-Object System.Collections.Generic.List[string]
        $argsList.Add('--diffusion-model'); $argsList.Add((Quote-ProcessArgument $job.Diffusion))
        $argsList.Add('--llm'); $argsList.Add((Quote-ProcessArgument $job.Llm))
        $argsList.Add('--vae'); $argsList.Add((Quote-ProcessArgument $job.Vae))
        $argsList.Add('--tokenizer'); $argsList.Add((Quote-ProcessArgument $job.Tokenizer))
        $argsList.Add('--cfg-scale'); $argsList.Add((ConvertFrom-SgDouble ([double]$job.Cfg)))
        $argsList.Add('--steps'); $argsList.Add([string]$job.Steps)
        $renderW = [int]$job.Width; $renderH = [int]$job.Height
        # v0.3.46 NIT fix: -W/-H are emitted exactly ONCE below (the speed-mode
        # block or the plain path). They used to be added here with the FULL
        # size AND again inside the speed-mode block with the DRAFT size - the
        # engine took the last pair, but duplicated flags are confusing in
        # logs and fragile with argument order.
        if ([long]$job.Seed -lt 0 -and $st.BatchIndex -eq 1 -and -not $st.PassTwoActive) {
            # Seed -1 (random) must be resolved ONCE per job so the batch stays
            # sequential like a single-process batch was.
            try { $job.Seed = Get-Random -Minimum 0 -Maximum 2147483647 } catch { $job.Seed = 42 }
            $log.AppendText(("`r`nRandom seed: this batch uses base seed {0} (images follow as seed+1, seed+2, ...)." -f $job.Seed))
        }
        $argsList.Add('-s'); $argsList.Add([string]([long]$job.Seed + $st.BatchIndex - 1))
        $argsList.Add('--batch-count'); $argsList.Add('1')
        $argsList.Add('--output-begin-idx'); $argsList.Add([string]$st.BatchIndex)
        $argsList.Add('--conditioning-cache-size'); $argsList.Add('1')
        # Speed modes (generation): render at a reduced size with the FULL step
        # count and then
        # Sootglass upscales the finished image in pixel space. No second sampling
        # pass runs at all, so nothing can introduce distorted detail - the
        # result is a faithful, possibly grainy enlargement of a small render.
        # VAE tiling for large renders: at big sizes the VAE encode/decode needs
# more GPU memory than the card has (live case: 18 GB requested for the
# VAE graph at 2720 x 1536 on a 12 GB card - the whole run died there,
# before a single sampling step). --vae-tiling processes encode and
# decode in spatial tiles with overlap, which cuts the VAE peak memory
# drastically with no visible effect on the image. Applied whenever the
# RENDER size exceeds about 3 megapixels (sizes up to ~2 MP are verified
# to work un-tiled); it only changes HOW the VAE runs, not the result.
$speedScale = 0.0
        switch ([string]$job.SpeedMode) {
            '2x' { $speedScale = 0.7 }
            '4x' { $speedScale = 0.5 }
            '8x' { $speedScale = 0.35 }
            'Fast' { $speedScale = [Math]::Min(0.35, 128.0 / [Math]::Min($job.Width, $job.Height)) }
        }
        $st.UpscaleTarget = $null
        if ($speedScale -gt 0) {
            $smallW = Get-SgScaledDimension ([int]$job.Width) $speedScale
            $smallH = Get-SgScaledDimension ([int]$job.Height) $speedScale
            if ($smallW -lt $job.Width -and $smallH -lt $job.Height) {
                $argsList.Add('-W'); $argsList.Add([string]$smallW)
                $argsList.Add('-H'); $argsList.Add([string]$smallH)
                $renderW = $smallW; $renderH = $smallH
                # (duplicate -W/-H pair removed - DeepSeek audit finding 7:
                # the values were identical so the engine took the last pair,
                # but the 'exactly ONCE' invariant was violated)
                $st.UpscaleTarget = @{ W = [int]$job.Width; H = [int]$job.Height; FromW = $smallW; FromH = $smallH }
            } else {
                $argsList.Add('-W'); $argsList.Add([string]$job.Width)
                $argsList.Add('-H'); $argsList.Add([string]$job.Height)
            }
        } else {
            $argsList.Add('-W'); $argsList.Add([string]$job.Width)
            $argsList.Add('-H'); $argsList.Add([string]$job.Height)
        }
        if (([double]$renderW * [double]$renderH) / 1000000.0 -gt 3.0) {
            $argsList.Add('--vae-tiling')
            $log.AppendText(("`r`nNote: {0} x {1} render - VAE tiling is on, so the encode/decode runs in memory-safe tiles instead of asking the GPU for one huge buffer." -f $renderW, $renderH))
        }
        # DeepSeek audit finding 9: $up must be THIS job's upscale target -
        # it used to leak from the caller's scope (null on image 1, stale on
        # later images, so the 'Fast mode: rendering image N small' status
        # never showed for image 1).
        $up = $st.UpscaleTarget
        # (v0.3.0: the improve-only arg handling - model passes and the img2img - was removed.)
        # v0.3.9 HOTFIX (empty-prompt bug): the -p line below used
        # $effectivePrompt, which was only defined in the LoRA block AFTER
        # this point - so the engine received an EMPTY positive prompt and
        # rendered unconditioned garbage (engine metadata showed prompt =
        # ""; user: 'Sootglass won't listen to my prompt'). The prompt + LoRA
        # tags are now built RIGHT HERE, immediately before -p.
        $passTwo = [bool]$st.PassTwoActive
        $effectivePrompt = [string]$job.Prompt
        if($passTwo -and $job.Pass2Prompt){ $effectivePrompt = [string]$job.Pass2Prompt }
        $loraTags = @()
        foreach($loraEntry in ([string]$script:Settings.LoraSelection -split '\|')) {
            if($loraEntry -match '^([^:]+):(.+)$'){
                $loraStem=$Matches[1].Trim(); $loraVal=0.0
                # v0.3.46 NIT fix: the engine tag regex is <lora:stem:strength>
                # with stem = [^:>]+ - a stem containing '>' or a newline
                # cannot be expressed in a tag, so skipping it (with a log
                # line) is safer than emitting a malformed tag.
                if($loraStem -match '[<>\r\n]'){
                    $log.AppendText(("`r`nLoRA skipped (file name is not usable in a <lora:stem:strength> prompt tag): {0}" -f $loraStem))
                    continue
                }
                if($loraStem -and [double]::TryParse(([string]$Matches[2]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$loraVal)){
                    if($loraVal -gt 0 -and $loraVal -le 1.5){
                        $loraPath = Join-Path (Ensure-SgLoraDir) ($loraStem + '.safetensors')
                        if(-not (Test-Path -LiteralPath $loraPath -PathType Leaf)){
                            $log.AppendText(("`r`nLoRA skipped (file missing in {0}): {1}" -f (Ensure-SgLoraDir), $loraStem))
                        } elseif(-not (Test-SgLoraFileValid $loraPath)){
                            # v0.3.46: a broken .safetensors (stub/truncated/
                            # not a safetensors at all) makes the engine abort the
                            # WHOLE run - so it is skipped here, with an honest
                            # log line, instead of killing every image.
                            $log.AppendText(("`r`nLoRA skipped ({0} is not a valid safetensors file - the engine would refuse the whole run): {1}" -f $loraStem, $loraStem))
                        } else {
                            $loraTags += ('<lora:' + $loraStem + ':' + [string]$loraVal.ToString([System.Globalization.CultureInfo]::InvariantCulture) + '>')
                        }
                    }
                }
            }
        }
        if($loraTags.Count -gt 0){
            $loraDirAbs2 = Ensure-SgLoraDir
            $argsList.Add('--lora-model-dir'); $argsList.Add((Quote-ProcessArgument $loraDirAbs2))
            $loraApplyMode = Get-SgLoraApplyMode
            $argsList.Add('--lora-apply-mode'); $argsList.Add($loraApplyMode)
            $effectivePrompt = ($effectivePrompt.Trim() + ' ' + ($loraTags -join ' ')).Trim()
            $log.AppendText(("`r`nLoRA: {0}" -f ($loraTags -join ' ')))
            $log.AppendText(("`r`nLoRA apply mode: {0}" -f $loraApplyMode))
        }
        # Empty prompt must never reach the engine (the safe-mode/history
        # paths above guarantee a non-empty job.Prompt; this guard makes the
        # failure LOUD instead of rendering unconditioned garbage).
        if([string]::IsNullOrWhiteSpace($effectivePrompt)){ throw 'Internal error: empty prompt for the engine - generation aborted (this is a Sootglass bug, not your prompt)' }
        $argsList.Add('-p'); $argsList.Add((Quote-ProcessArgument $effectivePrompt))
        $argsList.Add('-o'); $argsList.Add((Quote-ProcessArgument ([string]$st.CurrentFile)))
        # Optional sampler/scheduler: 'Default (model)' means the flag is omitted
        # so the engine keeps its model-specific choice. Choke-point guard (v0.2.0):
        # OLD sidecars can still carry the DISPLAY label 'Default (model)' â€” it
        # must never reach the engine as --sampling-method 'Default (model)'
        # (overnight error: unknown argument: (model)).
        $argSampler=[string]$job.SamplingMethod; if($argSampler -match '^Default \('){ $argSampler=$null }
        $argSched=[string]$job.Scheduler; if($argSched -match '^Default \('){ $argSched=$null }
        if ($argSampler) { $argsList.Add('--sampling-method'); $argsList.Add((Quote-ProcessArgument $argSampler)) }
        if ($argSched) { $argsList.Add('--scheduler'); $argsList.Add((Quote-ProcessArgument $argSched)) }
        # v0.3.46: LAYOUT/img2img - when a layout init image is set, pass it
        # with the init strength. The engine resizes the init image to the
        # render size and repaints from it (verified live with this model).
        # v0.3.46 FULL-SCENE 2-PASS: when the tick flags pass 2, this process
        # re-renders the SAME image slot: init = the pass-1 output file,
        # background-keep mask (black subject box), strength 1.0 - the flat
        # void becomes the prompt's scene while the new subject stays
        # bit-exact. CLI-verified chain (2026-11-26): eagle + frisbee ended
        # up inside ONE continuous beach scene, no card edge. $passTwo was
        # read at the prompt selection above.
        # v0.3.48 REFERENCE EDIT: -r passes the picture as a reference
        # (identity/framing conditioning), not as an init image. This is a
        # separate path from -i below: no --strength, no --mask, no pass 2.
        # It needs no --llm_vision; without a vision projector the engine
        # prints a text-only conditioning note and still preserves identity.
        if ($job.ReferenceImage -and -not $passTwo) {
            $refSrc = Get-AbsoluteAppPath ([string]$job.ReferenceImage)
            if (Test-Path -LiteralPath $refSrc -PathType Leaf) {
                $argsList.Add('-r'); $argsList.Add((Quote-ProcessArgument $refSrc))
                try { $log.AppendText("`r`nReference edit: -r " + [System.IO.Path]::GetFileName($refSrc)) } catch {}
            } else {
                try { $log.AppendText("`r`nReference edit: the reference image file is missing - this image runs as plain text-to-image.") } catch {}
            }
        }
        $initSrc = $null
        if ($passTwo -and $job.Pass2Prompt -and $job.InitMask2) {
            $initSrc = ((([string]$st.CurrentFile) -replace '\{','{{' -replace '\}','}}') -replace '%02d','{0:D2}') -f [int]$st.BatchIndex
        } elseif ($job.InitImage) {
            $initSrc = Get-AbsoluteAppPath ([string]$job.InitImage)
        }
        if ($initSrc -and (Test-Path -LiteralPath $initSrc -PathType Leaf)) {
            $argsList.Add('-i'); $argsList.Add((Quote-ProcessArgument $initSrc))
            $initStrArgs=0.45
            try { $initStrArgs=[double]$job.InitStrength } catch {}
            if($initStrArgs -lt 0.05){ $initStrArgs=0.05 }; if($initStrArgs -gt 0.99){ $initStrArgs=0.99 }
            $maskArgs=$null
            if($passTwo -and $job.InitMask2){
                $m2Abs=Get-AbsoluteAppPath ([string]$job.InitMask2)
                if(Test-Path -LiteralPath $m2Abs -PathType Leaf){ $maskArgs=$m2Abs }
            } elseif(-not $passTwo -and $job.InitMask){
                $maskAbs=Get-AbsoluteAppPath ([string]$job.InitMask)
                if(Test-Path -LiteralPath $maskAbs -PathType Leaf){ $maskArgs=$maskAbs }
            }
            if($maskArgs){
                # Background-fill passes (pass 2, or the 'background' mask
                # mode) must repaint the void FULLY - anything below 1.0 lets
                # the flat-color prior survive. Subject-change passes keep
                # the POSE instead: they run at the slider strength
                # (clamped 0.5-0.95), so the reference subject's structure
                # survives and the prompt transforms it in place - the
                # user-verified 'husky -> dragon at 0.7' behavior.
                if($passTwo -or $job.InitMaskMode -eq 'background'){
                    $initStrArgs=1.0
                } else {
                    if($initStrArgs -lt 0.5){ $initStrArgs=0.5 }
                    if($initStrArgs -gt 0.95){ $initStrArgs=0.95 }
                }
            }
            $argsList.Add('--strength'); $argsList.Add((ConvertFrom-SgDouble $initStrArgs))
            if($maskArgs){ $argsList.Add('--mask'); $argsList.Add((Quote-ProcessArgument $maskArgs)) }
        }
        # Negative prompt (engine flag -n), flattened to a single line like
        # the positive prompt.
        $effectiveNegative = [string]$job.NegativePrompt
        if ([bool]$script:Settings.SafeMode) {
            # Content filter (SafeMode key): also steer the SAMPLING away from sexual content with
            # concept words, in case a clean prompt still drifts that way.
            # Concept words only - a negative prompt cannot censor or follow
            # instructions (the real block is the prompt gate above).
            if ($effectiveNegative -notmatch '(?i)\b(nsfw|nude|naked)\b') {
                $effectiveNegative = ($effectiveNegative.Trim(', ') + ', nsfw, nude, naked, explicit, gore').Trim(', ')
                $log.AppendText("`r`nContent filter: safety terms (nsfw, nude, naked, explicit, gore) added to the negative prompt.")
            }
        }
        if ($effectiveNegative) { $argsList.Add('-n'); $argsList.Add((Quote-ProcessArgument $effectiveNegative)) }

        # v0.3.6 optional engine features (Generation... dialog -> 'Speed &
        # memory'). Each is a single flag; disabled means the flag is omitted
        # and the engine runs exactly as before.
        # SageAttention requires patched CUDA/SM80+ kernels. Passing it to
        # CPU or Vulkan aborts before the model can load, so allow the flag
        # only when CUDA is the explicitly selected backend.
        if ([string]$script:Settings.Backend -eq 'CUDA' -and [string]$script:Settings.SageAttention -eq '1') { $argsList.Add('--sage-attn') }
        # Modern engine memory management: keep the selected backend and
        # move only components that do not fit. The legacy blanket
        # --offload-to-cpu flag is intentionally not used: it disables this
        # automatic component-level placement.
        if ($script:Settings.Contains('AutoFit')) {
            if ([string]$script:Settings.AutoFit -eq '1') {
                $argsList.Add('--auto-fit'); $argsList.Add('on')
                # The engine's generic auto-fit cannot yet relocate the large
                # MOSS Qwen conditioner on a single-Vulkan-device setup. Keep
                # diffusion and VAE on Vulkan, but run the oversized BF16 text
                # encoder on CPU. This is component-level placement, not the
                # legacy blanket --offload-to-cpu mode.
                $llmNameForFit = try { [System.IO.Path]::GetFileName([string]$script:Settings.LlmPath) } catch { '' }
                if ([string]$script:Settings.Backend -eq 'Vulkan' -and $llmNameForFit -match '(?i)BF16') {
                    $argsList.Add('--backend'); $argsList.Add('diffusion=vulkan0,te=cpu,vae=vulkan0')
                }
            }
            else { $argsList.Add('--auto-fit'); $argsList.Add('off') }
        }
        if ([string]$script:Settings.CacheMode -eq 'easycache') { $argsList.Add('--cache-mode'); $argsList.Add('easycache') }
        # v0.3.7 advanced tuning flags (Generation... dialog -> 'Advanced
        # tuning'). Blank/off values mean the flag is omitted entirely.
        if ($script:Settings.Contains('Guidance')) {
            $tuneGuid=0.0
            if([double]::TryParse(([string]$script:Settings.Guidance).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$tuneGuid) -and -not [double]::IsNaN($tuneGuid) -and -not [double]::IsInfinity($tuneGuid)){ $argsList.Add('--guidance'); $argsList.Add((ConvertFrom-SgDouble $tuneGuid)) }
        }
        switch ([string]$script:Settings.Circular) {
            'xy' { $argsList.Add('--circular') }
            'x'  { $argsList.Add('--circularx') }
            'y'  { $argsList.Add('--circulary') }
        }
        $tuneRng=[string]$script:Settings.SamplerRng
        if ($tuneRng -in @('std_default','cuda','cpu')) { $argsList.Add('--sampler-rng'); $argsList.Add($tuneRng) }
        # v0.3.57 LIVE-VERIFIED (user 'still out of memory', 'no info anywhere'):
        # --max-vram 0 (unlimited) on a 12 GB CUDA card let the engine reserve
        # all 12 GiB for BF16 weights; the compute graph needs ~1.2 GB and even
        # a 512 benchmark failed ('workspace capacity check'). MaxVram 8 let
        # the same AND a 2048 render complete (VAE auto-tiles when tight).
        # With Auto-fit ON, SG therefore decides: budget = live free VRAM,
        # minus 3 GiB of graph headroom (and never above the user's tune value
        # when they set one). Auto-fit OFF = user value verbatim (old behavior).
        if ([string]$script:Settings.AutoFit -eq '1') {
            # v0.3.57 TRUTH FIX (user: 'its a lie kinda' - WDDM's memory.free
            # counter returned '1 MiB' while Windows' own GPU meter showed
            # 1.1 GB used on the same instant). The truth source is the same
            # perf counter Task Manager uses: 'GPU Process Memory > Dedicated
            # Usage' summed over all processes. free = total - used. The
            # nvidia-smi value is kept for comparison in the log.
            $sgFreeMib = 0.0; $sgSmiFreeMib = 0.0; $sgSmiTotalMib = 0.0
            $sgBudgetAdded = $false
            try {
                $smiExeClamp = Get-SgNvidiaSmiPath
                if ($smiExeClamp -and (Test-Path -LiteralPath $smiExeClamp -PathType Leaf)) {
                    $sgTail = & $smiExeClamp --query-gpu=memory.free,memory.total --format=csv,noheader,nounits 2>$null
                    if ($sgTail) {
                        $pair = ([string]$sgTail[0]) -split ','
                        if($pair.Count -ge 2){
                            [void][double]::TryParse(([string]$pair[0]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgSmiFreeMib)
                            [void][double]::TryParse(([string]$pair[1]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgSmiTotalMib)
                        }
                    }
                }
            } catch {}
            # Cross-check with the perf counter (matches Task Manager).
            $sgPerfUsedMib = -1.0
            try {
                $sgPerf = Get-Counter '\GPU Process Memory(*)\Dedicated Usage' -ErrorAction Stop
                # instance names look like 'pid_1234_luid_..'; pid_0 is the
                # kernel counter - sum only real per-process dedicated usage.
                $sgPerfUsedMib = (($sgPerf.CounterSamples | Where-Object { $_.InstanceName -match '^pid_(?!0_)' -and $_.CookedValue -gt 0 } | ForEach-Object { $_.CookedValue }) | Measure-Object -Sum).Sum / 1MB
                if($sgPerfUsedMib -le 0){ $sgPerfUsedMib = -1.0 } # no usable counter data = unreliable
            } catch {
                $sgPerfUsedMib = -1.0
            }
            if($sgPerfUsedMib -ge 0 -and $sgSmiTotalMib -gt 0){
                $sgFreeMib = [Math]::Max($sgSmiFreeMib, $sgSmiTotalMib - $sgPerfUsedMib)
                if ($sgSmiFreeMib -lt 2500 -and $sgFreeMib -gt 2500) {
                    $log.AppendText("`r`nNote: the WDDM free counter lied ($([Math]::Round($sgSmiFreeMib)) MiB); the Task-Manager-style reading gives $([Math]::Round($sgFreeMib)) MiB free - using the real one.")
                }
            } elseif ($sgSmiFreeMib -gt 0) { $sgFreeMib = $sgSmiFreeMib }
            if ($sgFreeMib -gt 0 -and $sgFreeMib -lt 2500) {
                # v0.3.57 (user: bench item reported '1 MiB free at launch' and
                # OOMed): the PREVIOUS engine of a multi-item queue releases its
                # VRAM asynchronously after the process exits - sample the
                # card for up to 7 s instead of trusting the first reading.
                # v0.3.57 (live 3 s sampling: the WDDM free counter FLAPS -
                # 2.4 to 8.2 GB within seconds while Windows trims memory).
                # A single low instant is no verdict: sample for up to 7 s and
                # keep the HIGHEST reading seen. High-water = the honest
                # 'the card ever had this much free during the window'.
                # v0.3.57 (live 3 s sampling: the WDDM free counter FLAPS -
                # 2.4 to 8.2 GB within seconds while Windows trims; a single
                # low instant is no verdict). Sampling for up to 20 s, keeping
                # the HIGH-WATER reading. v0.3.57 REAL FIX (user 'try that'):
                # a queue item must not launch into the wake of the previous
                # engine - WAIT until free >= ~9.7 GiB of next weights need
                # (or 9000 MiB, lowered by the user's tune value) before
                # continuing. Healthy recovery = no dialog at all; the dialog
                # path below only runs when the card is genuinely occupied.
                $sgFreeNeed = 9000.0
                try { if($script:Settings.Contains('MaxVram')) { $sgTuneV=0.0; if([double]::TryParse(([string]$script:Settings.MaxVram).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgTuneV) -and $sgTuneV -gt 0){ $sgFreeNeed = [Math]::Min($sgFreeNeed,[Math]::Round($sgTuneV*1024.0)) } } } catch {}
                for($sgWait=0;$sgWait -lt 20 -and $sgFreeMax -lt $sgFreeNeed;$sgWait++){
                    Start-Sleep -Seconds 1
                    try {
                        $clampOut = & $smiExeClamp --query-gpu=memory.free --format=csv,noheader,nounits 2>$null
                        if($clampOut){
                            $sgSample = 0.0
                            if([double]::TryParse(([string]$clampOut[0]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgSample) -and $sgSample -gt $sgFreeMax){ $sgFreeMax = $sgSample }
                        }
                    } catch {}
                }
                $sgFreeMib = $sgFreeMax
                if($sgWait -gt 0 -and $sgFreeMib -ge $sgFreeNeed){
                    $log.AppendText("`r`nGPU memory recovered to $([Math]::Round($sgFreeMib)) MiB free after $sgWait s of waiting for the previous engine's VRAM release - launching normally.")
                } else {
                    $log.AppendText("`r`nGPU memory: $([Math]::Round($sgFreeMib)) MiB free - HIGH-WATER reading during the counter-recovery wait (the counter reflects Windows trimming).")
                }
                # v0.3.57 (user pressed OK on the same warning for every item of
                # a multi-item queue - 'keep saying 1 MiB, but runs fine'):
                # remember the acknowledge for 5 minutes so one queue does not
                # nag once per engine with the same dialog.
                if ($sgFreeMib -lt 2500 -and $script:SgLowVramAck -and ((Get-Date) - $script:SgLowVramAck).TotalMinutes -lt 5) {
                    $log.AppendText("`r`nLow-VRAM warning already acknowledged recently - continuing with the max-vram 8 GiB fallback budget.")
                    $argsList.Add('--max-vram'); $argsList.Add((ConvertFrom-SgDouble 8.0))
                    # v0.3.57 FIX: this used to 'return' - which exited the
                    # whole launcher WITHOUT starting the engine (a bench item
                    # silently vanished after the first acknowledged warning).
                    $sgBudgetAdded = $true
                }
                if ($sgFreeMib -lt 2500) {
                    # Still occupied: never launch into a certain OOM. Ask on
                    # the UI thread (owner = log's form, $null on a worker
                    # thread where the message box simply does not block).
                    $sgOwner = $log.FindForm()
                    # Name the leftover engine processes if any are alive: SG
                    # starts its engines strictly one at a time, so ANY sd-cli
                    # process alive right now is an orphan (a hung engine that
                    # never exited - live case: one held the card all evening).
                    $sgOrphans = @(Get-Process sd-cli -ErrorAction SilentlyContinue)
                    $sgOrphanTxt = ''
                    if($sgOrphans.Count -gt 0){
                        $sgOrphanTxt = "`r`n`r`nLEFTOVER ENGINE PROCESS DETECTED (this is the memory thief): " + (($sgOrphans | ForEach-Object { $_.ProcessName+'.exe (PID '+$_.Id+' )' }) -join ', ')
                    }
                    $sgMsg = "Only $([Math]::Round($sgFreeMib)) MiB of GPU memory is free right now (the driver reports the card almost full).$sgOrphanTxt`r`n`r`nIf Task Manager > Performance > GPU shows LITTLE memory in use, this is a stuck Windows WDDM memory counter - fix without a reboot: press Windows+Ctrl+Shift+B (resets the graphics driver), then Cancel and re-run.`r`n`r`nPress OK to continue anyway (leftover engines stay), or Cancel to stop before launching the engine."
                    $sgChoice = [System.Windows.Forms.MessageBox]::Show($sgOwner,$sgMsg,'GPU almost fully occupied',[System.Windows.Forms.MessageBoxButtons]::OKCancel,[System.Windows.Forms.MessageBoxIcon]::Warning)
                    if ($sgChoice -eq [System.Windows.Forms.DialogResult]::OK -and $sgOrphans.Count -gt 0) {
                        # NEVER kill an sd-cli here: the "orphan" may be the
                        # engine of the user's own still-running queue -
                        # killing one aborted a real run with exit -1
                        # (live lesson 2026-12-03). Report only.
                        $log.AppendText("`r`nAn engine process is still running (PIDs: " + (($sgOrphans | ForEach-Object { $_.Id }) -join ', ') + "). It is left alone.")
                        try { $clampOut = & $smiExeClamp --query-gpu=memory.free --format=csv,noheader,nounits 2>$null; if($clampOut){ [void][double]::TryParse(([string]$clampOut[0]).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgFreeMib) } } catch {}
                        $log.AppendText("`r`nRe-sampled: $([Math]::Round($sgFreeMib)) MiB free.")
                    }
                    if ($sgChoice -ne [System.Windows.Forms.DialogResult]::OK) { $log.AppendText("`r`nEngine start stopped before launch: only $([Math]::Round($sgFreeMib)) MiB of GPU memory is free."); Complete-SgGen -FinalStatus 'Generation stopped before launch (GPU memory occupied).' ; return }
                    $log.AppendText("`r`nWARNING: launching with only $([Math]::Round($sgFreeMib)) MiB of free GPU memory - the engine will most likely run out of memory.")
                    # Counter looked stuck (user OK'd the warning): do not
                    # launch clamp-less anyway. Fall back to the live-verified
                    # working budget for this card (max-vram 8 completed 512
                    # and 2048 renders when the card genuinely had room).
                    $argsList.Add('--max-vram'); $argsList.Add((ConvertFrom-SgDouble 8.0))
                    $log.AppendText("`r`nStuck VRAM counter suspected - launching with the known-good budget max-vram 8 GiB.")
                    $sgBudgetAdded = $true
                    # Remember this acknowledge so the SAME warning does not
                    # nag once per item of the same queue (5 min window).
                    $script:SgLowVramAck = Get-Date
                }
            }
            if ($sgFreeMib -gt 0) {
                $log.AppendText("`r`nGPU memory at launch: $([Math]::Round($sgFreeMib)) MiB free on the render GPU.")
                $sgBudgetLimit = [Math]::Round(([double]$sgFreeMib / 1024.0) - 3.0, 1)
                if ($sgBudgetAdded) { $sgBudgetLimit = -1.0 } # budget already supplied above
                if ($sgBudgetLimit -lt 2.0 -and $sgFreeMib -ge 2500) {
                    # v0.3.57: a tight-but-not-critical card (2.5-5 GiB free)
                    # used to get NO clamp at all -> 'engine decides' -> OOM.
                    # With little room, keep only 1 GiB of headroom instead of
                    # 3, so a real budget still reaches the engine.
                    $sgBudgetLimit = [Math]::Round(([double]$sgFreeMib / 1024.0) - 1.0, 1)
                    if ($sgBudgetLimit -lt 1.5) { $sgBudgetLimit = 1.5 }
                }
                if ($sgBudgetLimit -ge 2.0) {
                    $tuneVram = 0.0; $sgUserBudget = -1.0
                    if ($script:Settings.Contains('MaxVram')) {
                        if([double]::TryParse(([string]$script:Settings.MaxVram).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$tuneVram) -and $tuneVram -gt 0){ $sgUserBudget = $tuneVram }
                    }
                    # 0 / blank = engine decides (verified too greedy here), so SG
                    # always supplies the clamped value; a user tune value only
                    # LOWERS the budget, never raises it above the clamp.
                    $sgBudget = $sgBudgetLimit
                    if ($sgUserBudget -gt 0 -and $sgUserBudget -lt $sgBudgetLimit) { $sgBudget = $sgUserBudget }
                    $argsList.Add('--max-vram'); $argsList.Add((ConvertFrom-SgDouble $sgBudget))
                    if ($script:Settings.Contains('MaxVram')) {
                        $uv = [string]$script:Settings.MaxVram
                        if ($uv -and $uv.Trim() -ne '0') { $log.AppendText("`r`nMax VRAM is adjusted by Auto-fit to $sgBudget GiB (your tune value: $uv GiB; 3 GiB graph headroom reserved).") }
                    }
                }
            } else {
                # v0.3.57 FIX (bench OOMed with '--max-vram 0' in its command
                # line): the live reading failed (nvidia-smi timed out or the
                # perf counter gave nothing), and the old code passed the user's
                # tune value VERBATIM - 0 means 'engine decides', which is the
                # verified-greedy setting on this card. With Auto-fit ON a
                # failed reading must still get the known-good fallback.
                $sgFallback = 8.0
                if ($script:Settings.Contains('MaxVram')) {
                    $sgFbUser = 0.0
                    if([double]::TryParse(([string]$script:Settings.MaxVram).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$sgFbUser) -and $sgFbUser -gt 0 -and $sgFbUser -lt $sgFallback){ $sgFallback = $sgFbUser }
                }
                $argsList.Add('--max-vram'); $argsList.Add((ConvertFrom-SgDouble $sgFallback))
                $log.AppendText("`r`nGPU memory reading unavailable - Auto-fit uses the known-good budget $sgFallback GiB (set a Max VRAM tune value to override).")
            }
        } elseif ($script:Settings.Contains('MaxVram')) {
            $tuneVram=0.0
            if([double]::TryParse(([string]$script:Settings.MaxVram).Trim(),[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$tuneVram) -and $tuneVram -ge 0){ $argsList.Add('--max-vram'); $argsList.Add((ConvertFrom-SgDouble $tuneVram)) }
        }
        if ([string]$script:Settings.EagerLoad -eq '1') { $argsList.Add('--eager-load') }
        if ([string]$script:Settings.DisablePrefetch -eq '1') { $argsList.Add('--disable-prefetch') }
        # (v0.3.8 LoRA prompt-tag build MOVED above the -p line, see the
        # v0.3.9 HOTFIX comment there - it used to run too late, leaving the
        # engine with an empty prompt.)
        # Live preview: the engine writes a small PNG every N denoiser steps
        # into a private temp folder; the 400 ms progress tick shows the
        # newest one in the Output preview pane. Old preview folders are
        # swept first so the temp area never grows unbounded.
        if ([string]$script:Settings.LivePreview -eq '1' -and [string]$script:Settings.PreviewMethod -ne 'none') {
            try {
                Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter 'sg-preview-*' -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -ne [string]$st.PreviewDir } |
                    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                # v0.3.45: also sweep pre-rename leftovers (moss-preview-*, old
                # MOSS-Model-Download folders) that the renamed sweep no longer matched.
                foreach($sweepPat in @('moss-preview-*','Sootglass-Model-Download-*','MOSS-Model-Download-*','Sootglass-Engine-Update-*','Sootglass-Update-*','Sootglass-Backup-Restore-*')){
                    # v0.3.54: abandoned model download resume parts (*.download.part.partN) - keep
                    # them for 3 days (so a resume after an app crash still works), then clean up.
                    # v0.3.54 audit B-9 (Qwen): this sweep previously sat ONLY inside the live-preview
                    # generation block - with preview off it never ran. It now runs at true startup
                    # right after Load-Settings (see top of script), AND here as a cheap per-generation sweep:
                    foreach($orphan in @(Get-ChildItem ([System.IO.Path]::Combine($script:AppRoot,'models')) -Filter '*.download.part*' -File -ErrorAction SilentlyContinue)){
                        try { if(((Get-Date)-$orphan.LastWriteTime).TotalDays -gt 3){ Remove-Item -LiteralPath $orphan.FullName -Force -ErrorAction SilentlyContinue } } catch {}
                    }
                    # v0.3.45: never sweep while a self-update download is in
                    # progress - its staging folder is one of these patterns.
                    if($script:SgSelfUpdateBusy){ break }
                    Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter $sweepPat -Directory -ErrorAction SilentlyContinue |
                        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                }
            } catch {}
            $st.PreviewDir = Join-Path ([System.IO.Path]::GetTempPath()) ('sg-preview-' + [System.IO.Path]::GetRandomFileName())
            [void][System.IO.Directory]::CreateDirectory($st.PreviewDir)
            $st.PreviewLast = $null
            # v0.3.9 preview decoder + update frequency (Generation dialog).
            $pvMethod=[string]$script:Settings.PreviewMethod
            if($pvMethod -eq 'tae'){
                $taesdPath=Join-Path $script:AppRoot 'models\taesd.safetensors'
                if(Test-Path -LiteralPath $taesdPath -PathType Leaf){ $argsList.Add('--taesd'); $argsList.Add((Quote-ProcessArgument $taesdPath)); $argsList.Add('--taesd-preview-only') }
                else { $pvMethod='proj'; $log.AppendText("`r`nLive preview: no models\taesd.safetensors found - using the fast built-in proj preview instead.") }
            }
            if($pvMethod -in @('proj','vae','tae')){ $argsList.Add('--preview'); $argsList.Add($pvMethod) }
            $pvInt=4
            if([int]::TryParse([string]$script:Settings.PreviewInterval,[ref]$pvInt)){ $pvInt=[Math]::Max(1,[Math]::Min(20,$pvInt)) }else{ $pvInt=4 }
            $argsList.Add('--preview-interval'); $argsList.Add([string]$pvInt)
            $argsList.Add('--preview-path'); $argsList.Add((Quote-ProcessArgument (Join-Path $st.PreviewDir 'sg_preview_%03d.png')))
        } else {
            $st.PreviewDir = $null; $st.PreviewLast = $null
        }

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $job.Engine
        $psi.Arguments = ($argsList -join ' ')
        # v0.3.57: remember the EXACT command line of this run. The run log
        # kept only the engine's stdout/stderr, so a failure could never be
        # compared with a success (the flag difference was invisible).
        try { $script:GenState.EngineCommandLine = ($job.Engine + ' ' + $psi.Arguments) } catch {}
        # Sootglass is a GUI front-end for the sd-cli command-line engine. When the
        # user wants full transparency, log the exact command line it runs
        # (prompts included - the log never leaves this computer).
        if (-not $script:Settings.Contains('ShowEngineCommandLine') -or [string]$script:Settings.ShowEngineCommandLine -eq '1') {
            $log.AppendText(("`r`nEngine command line: {0} {1}" -f $job.Engine, $psi.Arguments))
        }
        $psi.WorkingDirectory = $job.Root
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        # Target a specific physical GPU when the user selected one in setup.
        # Every vendor gets its own selection mechanism: CUDA_VISIBLE_DEVICES
        # (NVIDIA), HIP_VISIBLE_DEVICES (AMD ROCm), GGML_VK_VISIBLE_DEVICES
        # (Vulkan, any GPU) and ONEAPI_DEVICE_SELECTOR (Intel SYCL builds,
        # which take a 'backend:index' value rather than a bare index - it
        # was silently ignored before, so the selected card never applied).
        if ($job.GpuIndex -ge 0) {
            $deviceEnv = switch -Regex ([string]$job.Backend) { '^CUDA' { 'CUDA_VISIBLE_DEVICES'; break } '^HIP' { 'HIP_VISIBLE_DEVICES'; break } 'Vulkan' { 'GGML_VK_VISIBLE_DEVICES'; break } '^SYCL' { 'ONEAPI_DEVICE_SELECTOR'; break } default { $null } }
            if ($deviceEnv) {
                $deviceValue = [string]$job.GpuIndex
                if ($deviceEnv -eq 'ONEAPI_DEVICE_SELECTOR') { $deviceValue = 'level_zero:' + $deviceValue }
                $psi.EnvironmentVariables[$deviceEnv] = $deviceValue
            }
        }
        elseif ([string]$job.Backend -match '^CUDA') {
            # Automatic GPU: make the choice ourselves - the fastest physical
            # NVIDIA card, pinned by UUID (see Get-SgFastestCuda above).
            $sgAuto = Get-SgFastestCuda
            if ($sgAuto) { $psi.EnvironmentVariables['CUDA_VISIBLE_DEVICES'] = $sgAuto.Uuid }
        }
        # AMD (HIP) / Intel (SYCL): on Windows there is no driver tool we can
        # rely on to enumerate device UUIDs (no nvidia-smi equivalent ships
        # with the engine), so an automatic run stays at the engine's default
        # device - correct on the usual single-card setup. A user with more
        # than one AMD/Intel card picks one in Hardware / Setup explicitly.

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        $proc.EnableRaisingEvents = $false

        # Engine output capture on BACKGROUND RUNSPACE THREADS: PowerShell's
        # Register-ObjectEvent actions NEVER fire while the WinForms message
        # loop is running (the PS event queue is not pumped), so the old
        # event-based capture delivered NOTHING - live progress, %, ETA and
        # even the finished-run log all saw empty output for the whole life of
        # this feature. One reader per pipe blocks in ReadLine() and appends
        # every line to a synchronized hashtable that the timer tick reads.
        $st.Capture = [hashtable]::Synchronized(@{ Out = ''; Err = '' })
        # v0.3.45 (fix): dispose the PREVIOUS image's reader runspaces - they
        # were overwritten unreferenced and leaked two runspaces per image.
        foreach($oldRunner in @($st.CaptureRunners)) { try { $oldRunner.Stop() } catch {}; try { $oldRunner.Dispose() } catch {} }
        $st.CaptureRunners = @()
        $st.CaptureAsync = @()

        try {
            [void]$proc.Start()
            # POWER SAVER (v0.2.5): when the user needs the PC for something
            # else, the engine process runs at a lower priority so Windows
            # gives the CPU first (and the GPU scheduler follows process
            # priority on WDDM) to whatever the user is actually using.
            # The job still finishes - just slower. 'Off' changes nothing.
            $psMode = if ($script:Settings.Contains('PowerSaver')) { [string]$script:Settings.PowerSaver } else { 'Off' }
            switch ($psMode) {
                'Gentle' {
                    try { $proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal; $log.AppendText("`r`nPower saver (Gentle): the engine runs at below-normal priority - other programs get the CPU and GPU first. Generation is slower but still finishes.") } catch {}
                }
                'Max saving' {
                    try { $proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Idle; $log.AppendText("`r`nPower saver (Max saving): the engine runs at lowest priority - the PC stays fully responsive for everything else. Generation can take much longer.") } catch {}
                }
                default { }
            }
            # Start independent readers after the process exists so neither
            # redirected pipe can fill while the other is being drained.
            $captureReaders=Start-SgCaptureReaders $proc $st.Capture
            $st.CaptureRunners=$captureReaders.Runners
            $st.CaptureAsync=$captureReaders.Async
            $st.Process = $proc
            $script:ActiveProcess = $proc
            $st.ImageStartedAt = Get-Date
            $st.ImageProgress = 0
            $st.StepNum = 0; $st.StepDen = 0
        $st.CurrentImageIndex = $st.BatchIndex
            $passSuffix = if($st.PassTwoActive){' - pass 2: filling the background scene'}else{''}
            if ($keepBatchPaused) {
                if (Suspend-SgProcess $proc) {
                    $st.Paused = $true
                    $btnPause.Text = '&Resume'
                    $status.Text = ("PAUSED - image {0} of {1} frozen (VRAM stays allocated). Click Resume to continue." -f $st.BatchIndex, $job.Count)
                } else {
                    $st.Paused = $false; $st.PausedAt = $null
                    $btnPause.Text = '&Pause'
                    $status.Text = ("Rendering image {0} of {1} (seed {2}){3}..." -f $st.BatchIndex, $job.Count, ([long]$job.Seed + $st.BatchIndex - 1), $passSuffix)
                    $log.AppendText("`r`nPause could not be maintained after skipping; the next image is running.")
                }
            } else {
                $st.Paused = $false; $st.PausedAt = $null
                $btnPause.Text = '&Pause'
                $status.Text = ("Rendering image {0} of {1} (seed {2}){3}..." -f $st.BatchIndex, $job.Count, ([long]$job.Seed + $st.BatchIndex - 1), $passSuffix)
                if ($up) { $status.Text = ("Fast mode: rendering image {0} of {1} small (upscales when done){2}..." -f $st.BatchIndex, $job.Count, $passSuffix) }
            }
        } catch {
            # v0.3.53: the internal empty-prompt guard used to be reported as
            # an engine-start failure - the engine was never even started.
            if ($_.Exception.Message -like 'Internal error:*') {
                $msg = $_.Exception.Message
                $log.AppendText("`r`n$msg")
                [void](Write-SgErrorLog 'Sootglass internal bug - generation aborted' $msg)
                [void]$st.Results.Add([pscustomobject]@{ Path = ([string]$st.CurrentFile); ExitCode = -1; Seed = $job.Seed; Output = $msg })
                Complete-SgGen 'Generation aborted - internal bug (please report)'
                Start-SgNextBench
                return
            }
            $msg = "Failed to start engine: $($_.Exception.Message)"
            $log.AppendText("`r`n$msg")
            [void](Write-SgErrorLog 'Sootglass engine start failure' $msg)
            [void]$st.Results.Add([pscustomobject]@{ Path = ([string]$st.CurrentFile); ExitCode = -1; Seed = $job.Seed; Output = $msg })
            Complete-SgGen 'Generation failed - the engine could not be started'
            Start-SgNextBench
        }
    }

    function Resize-SgImageTo([string]$Path,[int]$TargetW,[int]$TargetH) {
        # Faithful pixel-space enlargement (high-quality bicubic): geometry is
        # preserved exactly; grain may show but features never warp.
        # Read the file bytes first: Image.FromFile keeps a lock on the file and
        # saving over that same locked file fails with a generic GDI+ error -
        # which silently kept every fast-mode render at its small size.
        $srcBytes=[System.IO.File]::ReadAllBytes($Path)
        $ms=New-Object System.IO.MemoryStream (,$srcBytes)
        $img=[System.Drawing.Image]::FromStream($ms)
        try {
            $bmp=New-Object System.Drawing.Bitmap($TargetW,$TargetH)
            try {
                $g=[System.Drawing.Graphics]::FromImage($bmp)
                try {
                    $g.InterpolationMode=[System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::HighQuality
                    $g.PixelOffsetMode=[System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                    $g.CompositingQuality=[System.Drawing.Drawing2D.CompositingQuality]::HighQuality
                    $g.DrawImage($img,0,0,$TargetW,$TargetH)
                } finally { $g.Dispose() }
                # v0.3.53: this save REPLACES the engine output (often the
                # only copy). A failed in-place GDI+ save leaves a truncated
                # file - the image is gone. Write a temp file first, back the
                # original up, swap, then clean up. Any failure restores the
                # original bytes.
                $sgTmp = "$Path.sgtmp"
                $sgBak = "$Path.sgbak"
                $bmp.Save($sgTmp,[System.Drawing.Imaging.ImageFormat]::Png)
                [System.IO.File]::Copy($Path,$sgBak,$true)
                try {
                    [System.IO.File]::Delete($Path)
                    [System.IO.File]::Move($sgTmp,$Path)
                    try { [System.IO.File]::Delete($sgBak) } catch {}
                } catch {
                    try { [System.IO.File]::Copy($sgBak,$Path,$true) } catch {}
                    try { [System.IO.File]::Delete($sgTmp) } catch {}
                    try { [System.IO.File]::Delete($sgBak) } catch {}
                    throw
                }
            } finally { $bmp.Dispose() }
        } finally { $img.Dispose(); $ms.Dispose() }
    }


    function Complete-SgBatchImage {
        # Processes ONE finished batch image: upscale (speed modes), sidecar,
        # results and the generated-files list. Used BOTH live (while the
        # engine renders the next images - the resize is CPU work and
        # generation is GPU work, so they overlap; user request) and at batch
        # end for whatever is left. Returns $true when the file was there.
        param($st,$job,$i,$thisSeed,$up)
        $patternBase = ((([string]$st.CurrentFile) -replace '\{','{{' -replace '\}','}}')) -replace '%02d','{0:D2}'
        $file = $patternBase -f $i
        if (-not (Test-Path -LiteralPath $file)) { return $false }
        if (-not (Test-SgPngValid $file)) {
            # File exists but is not a decodable PNG (truncated write: disk
            # full, power loss, antivirus interference). Never list it.
            [void]$st.Results.Add([pscustomobject]@{ Path = $file; ExitCode = 0; Seed = $thisSeed; Output = 'Image file is corrupt or incomplete (write interrupted?) - not added to the list; the file stays on disk' })
            return $false
        }
        $upscaledNote = $null
        if ($up) {
            try {
                Resize-SgImageTo $file ([int]$up.W) ([int]$up.H)
                $upscaledNote = ('upscaled from {0} x {1}' -f $up.FromW, $up.FromH)
            } catch {
                $upscaledNote = ('kept at engine size {0} x {1} (resize failed: {2})' -f $up.FromW, $up.FromH, $_.Exception.Message)
            }
        }
        # v0.3.46: PIXEL-EXACT KEEP. The engine's masked inpaint keeps the
        # black region only approximately (VAE roundtrip deviation + bleed
        # that grows with strength - delegated CLI verification 2026-11-27),
        # so the black mask pixels are composited back from the init image
        # after the engine returns. Single-pass masked modes only: the 'all'
        # 2-pass chain has overlapping keep regions across its two passes.
        try {
            if($job.InitImage -and $job.InitMask -and @('painted','subject','background') -contains [string]$job.InitMaskMode){
                [void](Restore-SgMaskedKeepRegion $file (Get-AbsoluteAppPath ([string]$job.InitImage)) (Get-AbsoluteAppPath ([string]$job.InitMask)))
            }
        } catch {}
        try {
            # The sidecar must record the ACTUAL saved size: for a speed-mode
            # run the pixel upscaler resizes the file first - the job's
            # own W/H would then be wrong (misleading info/readouts).
            $realW = [int]$job.Width; $realH = [int]$job.Height
            try {
                $imgDim = [System.Drawing.Image]::FromFile($file)
                $realW = $imgDim.Width; $realH = $imgDim.Height
                $imgDim.Dispose()
            } catch {}
            $meta = [ordered]@{
                Width = $realW; Height = $realH
                Steps = $job.Steps; CfgScale = $job.Cfg; Seed = $thisSeed
                Backend = $job.Backend
                # v0.3.57 (user: 'sum my benchmarks up from the 3 models' - the
                # sidecars never recorded WHICH model ran): model file name.
                Model = $(try {[System.IO.Path]::GetFileName([string]$job.Diffusion)}catch{$null})
                SpeedMode = [string]$job.SpeedMode
                UpscaledFrom = $upscaledNote
                # v0.3.45: engine timing for THIS image (null when unknown,
                # e.g. a sidecar rewritten by an older version or a failed run).
                SamplingSeconds = $null; TotalSeconds = $null; ItPerSec = $null
                Sampler = $(if($job.SamplingMethod){ [string]$job.SamplingMethod }else{ $null })
                Scheduler = $(if($job.Scheduler){ [string]$job.Scheduler }else{ $null })
                # v0.3.46: layout/img2img origin (null for plain txt2img).
                # v0.3.48: reference edits record their -r picture separately
                # (InitImage stays null: no img2img strength/mask was used).
                ReferenceImage = $(if($job.ReferenceImage){ Get-RelativeAppPath ([string]$job.ReferenceImage) }else{ $null })
                InitImage = $(if($job.InitImage){ Get-RelativeAppPath ([string]$job.InitImage) }else{ $null })
                InitStrength = $(if($job.InitImage){ [Math]::Round($(if($job.InitMask -and ($job.InitMaskMode -eq 'background' -or $job.InitMaskMode -eq 'all')){ 1.0 }else{ [double]$job.InitStrength }),2) }else{ $null })
                InitMask = $(if($job.InitMask){ Get-RelativeAppPath ([string]$job.InitMask) }else{ $null })
                InitMaskMode = $(if($job.InitImage -and $job.InitMaskMode){ [string]$job.InitMaskMode }else{ $null })
                GeneratedAt = (Get-Date).ToString('o'); Engine = $job.Engine
            }
            try {
                if ($st.ImageTimings.ContainsKey([int]$i)) {
                    $imgT = $st.ImageTimings[[int]$i]
                    if ($imgT.SamplingSec -gt 0) {
                        $meta.SamplingSeconds = [Math]::Round([double]$imgT.SamplingSec,2)
                        # v0.3.46 fix (user noticed 'steps 43 instead of 50'):
                        # with an init image the engine runs steps x strength
                        # denoising steps (0.85 x 50 = 43) - the sidecar it/s
                        # and EffectiveSteps must reflect what the engine
                        # ACTUALLY ran, not the selected step count.
                        $effSteps=[int]$job.Steps
                        try { if($job.InitImage -and [double]$job.InitStrength -gt 0 -and [double]$job.InitStrength -lt 1){ $effSteps=[int][Math]::Ceiling([int]$job.Steps*[double]$job.InitStrength) } } catch {}
                        if($effSteps -lt 1){ $effSteps=[int]$job.Steps }
                        $meta.ItPerSec = [Math]::Round($effSteps/[double]$imgT.SamplingSec,2)
                        if($effSteps -ne [int]$job.Steps){ $meta.EffectiveSteps = $effSteps }
                    }
                    if ($imgT.WallSec -gt 0) { $meta.TotalSeconds = [double]$imgT.WallSec }
                }
            } catch {}
            if ($script:HistoryPassphrase) {
                $meta.PromptProtected = Protect-SgPayload ([string]$job.Prompt) $script:HistoryPassphrase
                if ($job.NegativePrompt) { $meta.NegativePromptProtected = Protect-SgPayload ([string]$job.NegativePrompt) $script:HistoryPassphrase }
            } elseif (-not $script:HistoryLocked) {
                $meta.Prompt = [string]$job.Prompt
                if ($job.NegativePrompt) { $meta.NegativePrompt = [string]$job.NegativePrompt }
            }
            # Sidecar goes into the 'metadata' subfolder (see Get-SgSidecarPath)
            $sidePath = Get-SgSidecarPath $file
            $sideDir = [System.IO.Path]::GetDirectoryName($sidePath)
            if (-not (Test-Path -LiteralPath $sideDir)) { New-Item -ItemType Directory -Path $sideDir -Force | Out-Null }
            $meta | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $sidePath -Encoding UTF8
        } catch { try { [void](Write-SgErrorLog 'Image sidecar could not be written' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
        [void]$st.Results.Add([pscustomobject]@{ Path = $file; ExitCode = 0; Seed = $thisSeed; Output = 'OK' })
        # Newest file goes to the TOP of the list and is selected (user
        # request: the last generated file must be the highlighted one).
        $nm=[System.IO.Path]::GetFileName($file)
        [void]$fileList.Items.Insert(0,$file)
        [void]$script:GeneratedFiles.Add($file)
        $fileList.SelectedIndex = 0
        return $true
    }

    function On-SgGenTimerTick {
        $st = $script:GenState
        $up = $st.UpscaleTarget
        if ($null -eq $st.Process) { return }
        # Paused: the engine process is frozen, so no new output appears and
        # progress/ETA/power updates would only lie - skip them entirely. If
        # the process died while paused, fall through to normal handling.
        if ($st.Paused) {
            if (-not $st.Process.HasExited) { return }
            if ($st.SkipRequested -and -not $st.CancelRequested) {
                # Skipping the frozen image must not unpause the rest of the batch.
                $pauseNow = Get-Date
                if ($st.PausedAt) {
                    $pauseSpan = ($pauseNow - $st.PausedAt).TotalSeconds
                    if ($st.JobStartedAt) { $st.JobStartedAt = $st.JobStartedAt.AddSeconds($pauseSpan) }
                    if ($st.ImageStartedAt) { $st.ImageStartedAt = $st.ImageStartedAt.AddSeconds($pauseSpan) }
                    $st.PausedTotalSec = [double]$st.PausedTotalSec + $pauseSpan
                }
                $st.PausedAt = $pauseNow
            } else {
                $st.Paused = $false; $st.PausedAt = $null
                $btnPause.Text = '&Pause'
            }
        }
        if (-not $st.Process.HasExited) { Update-SgLiveProgress; return }

        # This run has finished (one process = one image in v0.3.9).
        $exitCode = $st.Process.ExitCode
        $st.LastExitCode = $exitCode
        $job = $st.Job
        # v0.3.46 2-PASS (DeepSeek audit finding 4): both passes share the
        # image index, so durations/timings must COMBINE across passes -
        # otherwise 'avg Xs/image' and the benchmark ETA underestimate a
        # 2-pass batch by ~2x. Pass 1 stores its wall time; pass 2 adds the
        # sum as the single per-image sample.
        $thisWall = 0.0
        if ($st.ImageStartedAt) { $thisWall = [Math]::Max(0.1, ((Get-Date) - $st.ImageStartedAt).TotalSeconds) }
        if ($st.ImageStartedAt -and [int]$st.CurrentImageIndex -gt 0 -and -not $st.SkipRequested) {
            if ($st.PassTwoActive) {
                $combined = $thisWall
                try { if ($null -ne $st.PassOneWall) { $combined = [Math]::Max(0.1, ($combined + [double]$st.PassOneWall)) } } catch {}
                [void]$st.ImageDurations.Add($combined)
            } else {
                $st.PassOneWall = $thisWall
                if (-not ($job.Pass2Prompt -and $job.InitMask2)) { [void]$st.ImageDurations.Add($thisWall) }
            }
        }

        # Let both readers finish draining (pipes close at exit) before
        # reading the final output.
        for($captureIndex=0;$captureIndex -lt $st.CaptureRunners.Count;$captureIndex++) {
            try {
                if($st.CaptureAsync[$captureIndex]) {
                    [void]$st.CaptureRunners[$captureIndex].EndInvoke($st.CaptureAsync[$captureIndex])
                }
            } catch {}
        }
        $stdout = [string]$st.Capture.Out
        $stderr = [string]$st.Capture.Err
        # Engines sometimes echo their input. Keep prompt text out of logs and diagnostic reports.
        if (-not [string]::IsNullOrEmpty([string]$job.Prompt)) {
            $stdout = $stdout.Replace([string]$job.Prompt, '[prompt redacted]')
            $stderr = $stderr.Replace([string]$job.Prompt, '[prompt redacted]')
        }
        $st.LastStdout = $stdout
        $st.LastStderr = $stderr
        $st.LastExitCode = $exitCode
        # v0.3.45: record THIS image's engine timing while its own stdout is
        # still the current one (the tick starts the next run right after).
        if ($st.ImageStartedAt -and [int]$st.CurrentImageIndex -gt 0 -and -not $st.SkipRequested) {
            $timingWall=[Math]::Max(0.1,((Get-Date) - $st.ImageStartedAt).TotalSeconds)
            $timingSampling=0.0
            try { $smT=[regex]::Match($stdout,'(?i)sampling completed, taking ([0-9.]+)\s*s'); if($smT.Success){ $timingSampling=[double]$smT.Groups[1].Value } } catch {}
            # 2-PASS: combine with the pass-1 timing (same image index).
            try {
                if ($st.PassTwoActive -and $null -ne $st.PassOneTiming) {
                    $timingWall=[Math]::Max(0.1,($timingWall+[double]$st.PassOneTiming.WallSec))
                    $timingSampling=[Math]::Max(0.0,($timingSampling+[double]$st.PassOneTiming.SamplingSec))
                }
            } catch {}
            try { $st.ImageTimings[[int]$st.CurrentImageIndex]=[pscustomobject]@{ SamplingSec=$timingSampling; WallSec=[Math]::Round($timingWall,1) } } catch {}
        }
        if ($exitCode -ne 0) {
            $st.LastErrorSummary = "Engine exit code $exitCode for a batch of $($job.Count) image(s)"
        }

        # Drain remaining data
        foreach($runner in @($st.CaptureRunners)) {
            try { $runner.Stop() } catch {}
            try { $runner.Dispose() } catch {}
        }
        $st.CaptureRunners = @()
        $st.CaptureAsync = @()
        $st.Capture = $null

        try { $st.Process.Dispose() } catch {}
        $st.Process = $null
        $script:ActiveProcess = $null

        # v0.3.9 per-image runs: this process rendered exactly ONE image
        # ($st.BatchIndex). Decide what happens next before the batch-end
        # bookkeeping below: Skip abandons it, an engine failure stops the
        # rest, otherwise the next image starts immediately and the file
        # just saved is upscaled + listed right now.
        $imgIndex = [int]$st.BatchIndex
        $imgFailed = ($exitCode -ne 0)
        if ($st.SkipRequested -and -not $st.CancelRequested) {
            $st.SkipRequested = $false
            [void]$st.SkippedImages.Add($imgIndex)
            # A skipped image is INTENTIONAL, not a failure: taskkill /F gives
            # the process exit code 1, which must not leak into the batch-end
            # summary (live case: skipping the last image reported 'engine
            # returned exit code 1' and wrote an error report).
            $exitCode = 0
            $st.LastExitCode = 0
            $log.AppendText(("`r`nImage {0} of {1} skipped on request - nothing was kept for it." -f $imgIndex, $job.Count))
        } elseif ($imgFailed -and -not $st.CancelRequested) {
            $log.AppendText(("`r`nEngine failed on image {0} of {1} (exit code {2}) - stopping the remaining {3} image(s)." -f $imgIndex, $job.Count, $exitCode, [Math]::Max(0, ([int]$job.Count - $imgIndex))))
            $st.CancelRequested = $true
        }
        # v0.3.46 FULL-SCENE 2-PASS: pass 1 (subject change) succeeded -
        # immediately re-run the SAME image slot as pass 2: init = the image
        # just rendered, background-keep mask, strength 1.0. The flat void
        # becomes the prompt's scene while the new subject stays bit-exact.
        # DeepSeek audit: only chain when the pass-1 output AND mask2 really
        # exist - otherwise pass 2 would silently degrade to a plain txt2img
        # of the background prompt; keeping the verified pass-1 result is
        # the correct fallback.
        $pass1File = (((([string]$st.CurrentFile) -replace '\{','{{' -replace '\}','}}')) -replace '%02d','{0:D2}') -f $imgIndex
        $canChain = (-not $imgFailed -and -not $st.CancelRequested -and -not ($st.SkippedImages -contains $imgIndex) -and -not $st.PassTwoActive -and $job.Pass2Prompt -and $job.InitMask2 -and (Test-Path -LiteralPath $pass1File -PathType Leaf) -and (Test-Path -LiteralPath (Get-AbsoluteAppPath ([string]$job.InitMask2)) -PathType Leaf))
        if ($canChain) {
            $st.PassTwoActive = $true
            $log.AppendText(("`r`nImage {0}: subject pass done - starting pass 2 (background scene fill, strength 1.0)." -f $imgIndex))
            Start-SgBatchEngine -SameImage
            return
        }
        if (-not $canChain -and $job.Pass2Prompt -and $job.InitMask2 -and -not ($st.SkippedImages -contains $imgIndex)) {
            # Not chaining (missing pass-1 file/mask2 or pass-1 failure): the
            # stored pass-1 duration IS this image's sample - add it now.
            try { if ($null -ne $st.PassOneWall) { [void]$st.ImageDurations.Add([Math]::Max(0.1,[double]$st.PassOneWall)) } } catch {}
            $st.PassOneWall = $null
            if (-not $imgFailed -and -not $st.CancelRequested) {
                $log.AppendText(("`r`nImage {0}: pass 2 was NOT chained (pass-1 output or background mask missing) - the pass-1 result is kept as the final image." -f $imgIndex))
            }
        }
        $wasPassTwo = $st.PassTwoActive
        $st.PassTwoActive = $false
        # DeepSeek audit: when pass 2 FAILS, the pass-1 image on disk is a
        # valid finished PNG - complete/register it instead of letting the
        # batch-end loop mislabel it as corrupt.
        if ((-not $imgFailed -or ($job.Pass2Prompt -and $wasPassTwo)) -and -not ($st.SkippedImages -contains $imgIndex) -and -not ($st.LiveCompletedImages -contains $imgIndex)) {
            $thisSeedNow = [long]$job.Seed + ($imgIndex - 1)
            if (Complete-SgBatchImage -st $st -job $job -i $imgIndex -thisSeed $thisSeedNow -up $st.UpscaleTarget) { [void]$st.LiveCompletedImages.Add($imgIndex) }
        }
        if (-not $st.CancelRequested -and $imgIndex -lt [int]$job.Count) {
            Start-SgBatchEngine
            return
        }

        # Per-image seeds: the new engine (0d71f96) does not print per-image
        # seeds any more - batch seeds are sequential (job seed + index - 1),
        # the same rule the old fallback used. Old builds' logs still parse.
        $seedMap = @{}
        foreach ($m in [regex]::Matches($stdout, '(?i)generating image:\s*(\d+)\s*/\s*(\d+)\s*-\s*seed\s*(-?\d+)')) {
            $seedMap[[int]$m.Groups[1].Value] = [long]$m.Groups[3].Value
        }

        # Speed modes: enlarge the small renders to the chosen target size now.
        $up = $st.UpscaleTarget
        if ($up) {
            $status.Text = 'Upscaling results to full size...'
            $f.Refresh()
        }

        $patternBase = ((([string]$st.CurrentFile) -replace '\{','{{' -replace '\}','}}')) -replace '%02d','{0:D2}'
        $ok = 0
        $missing = New-Object System.Collections.Generic.List[string]
        $corrupt = New-Object System.Collections.Generic.List[string]
        for ($i = 1; $i -le $job.Count; $i++) {
            # Already upscaled + registered live while the engine was still
            # rendering the rest (CPU/GPU overlap) - just count it.
            if ($st.LiveCompletedImages -contains $i) { $ok++; continue }
            # Skipped images (v0.3.9) were intentionally never rendered -
            # they are neither completed nor missing.
            if ($st.SkippedImages -contains $i) { continue }
            $file = $patternBase -f $i
            $thisSeed = if ($seedMap.ContainsKey($i)) { $seedMap[$i] } else { $job.Seed + ($i - 1) }
            if ($exitCode -eq 0 -and (Test-Path -LiteralPath $file) -and (Test-SgPngValid $file)) {
                $ok++
                $upscaledNote = $null
                if ($up) {
                    try {
                        Resize-SgImageTo $file ([int]$up.W) ([int]$up.H)
                        $upscaledNote = ('upscaled from {0} x {1}' -f $up.FromW, $up.FromH)
                    } catch {
                        $upscaledNote = ('kept at engine size {0} x {1} (resize failed: {2})' -f $up.FromW, $up.FromH, $_.Exception.Message)
                    }
                }
                # The sidecar must record the ACTUAL saved size (same rule as
                # the live path). Regression note: this readback existed in
                # v0.1.84 but was lost from THIS path in a later edit round.
                $realW = [int]$job.Width; $realH = [int]$job.Height
                try {
                    $imgDim = [System.Drawing.Image]::FromFile($file)
                    $realW = $imgDim.Width; $realH = $imgDim.Height
                    $imgDim.Dispose()
                } catch {}
                try {
                    $meta = [ordered]@{
                        Width = $realW; Height = $realH
                        Steps = $job.Steps; CfgScale = $job.Cfg; Seed = $thisSeed
                        Backend = $job.Backend
                        Model = $(try {[System.IO.Path]::GetFileName([string]$job.Diffusion)}catch{$null})
                        SpeedMode = [string]$job.SpeedMode
                        UpscaledFrom = $upscaledNote
                        Sampler = $(if($job.SamplingMethod){ [string]$job.SamplingMethod }else{ $null })
                        Scheduler = $(if($job.Scheduler){ [string]$job.Scheduler }else{ $null })
                        # v0.3.53: the batch-end path used to omit the origin
                        # fields the live path records - its sidecars showed
                        # less in the image-info panel than everyone else's.
                        ReferenceImage = $(if($job.ReferenceImage){ Get-RelativeAppPath ([string]$job.ReferenceImage) }else{ $null })
                        InitImage = $(if($job.InitImage){ Get-RelativeAppPath ([string]$job.InitImage) }else{ $null })
                        InitStrength = $(if($job.InitImage){ [Math]::Round($(if($job.InitMask -and ($job.InitMaskMode -eq 'background' -or $job.InitMaskMode -eq 'all')){ 1.0 }else{ [double]$job.InitStrength }),2) }else{ $null })
                        InitMask = $(if($job.InitMask){ Get-RelativeAppPath ([string]$job.InitMask) }else{ $null })
                        InitMaskMode = $(if($job.InitImage -and $job.InitMaskMode){ [string]$job.InitMaskMode }else{ $null })
                        SamplingSeconds = $null; TotalSeconds = $null; ItPerSec = $null
                        GeneratedAt = (Get-Date).ToString('o'); Engine = $job.Engine
                    }
                    # v0.3.53: record the same measured timings the live path
                    # does - batch-end sidecars used to lose them.
                    try {
                        if ($st.ImageTimings.ContainsKey([int]$i)) {
                            $imgT = $st.ImageTimings[[int]$i]
                            if ($imgT.SamplingSec -gt 0) {
                                $meta.SamplingSeconds = [Math]::Round([double]$imgT.SamplingSec,2)
                                $effSteps=[int]$job.Steps
                                try { if($job.InitImage -and [double]$job.InitStrength -gt 0 -and [double]$job.InitStrength -lt 1){ $effSteps=[int][Math]::Ceiling([int]$job.Steps*[double]$job.InitStrength) } } catch {}
                                if($effSteps -lt 1){ $effSteps=[int]$job.Steps }
                                $meta.ItPerSec = [Math]::Round($effSteps/[double]$imgT.SamplingSec,2)
                                if($effSteps -ne [int]$job.Steps){ $meta.EffectiveSteps = $effSteps }
                            }
                            if ($imgT.WallSec -gt 0) { $meta.TotalSeconds = [double]$imgT.WallSec }
                        }
                    } catch {}
                    if ($script:HistoryPassphrase) {
                        # A code is set and entered: prompts stay encrypted in the sidecar.
                        $meta.PromptProtected = Protect-SgPayload ([string]$job.Prompt) $script:HistoryPassphrase
                        if ($job.NegativePrompt) { $meta.NegativePromptProtected = Protect-SgPayload ([string]$job.NegativePrompt) $script:HistoryPassphrase }
                    } elseif (-not $script:HistoryLocked) {
                        # With no code configured, sidecar prompts are plain.
                        # If saved history is locked, omit prompts rather than
                        # exposing them while continuing without the code.
                        $meta.Prompt = [string]$job.Prompt
                        if ($job.NegativePrompt) { $meta.NegativePrompt = [string]$job.NegativePrompt }
                    }
                    # Sidecar goes into the 'metadata' subfolder (see Get-SgSidecarPath)
                    $sidePath = Get-SgSidecarPath $file
                    $sideDir = [System.IO.Path]::GetDirectoryName($sidePath)
                    if (-not (Test-Path -LiteralPath $sideDir)) { New-Item -ItemType Directory -Path $sideDir -Force | Out-Null }
                    $meta | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $sidePath -Encoding UTF8
                } catch { try { [void](Write-SgErrorLog 'Image sidecar could not be written' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
                [void]$st.Results.Add([pscustomobject]@{ Path = $file; ExitCode = $exitCode; Seed = $thisSeed; Output = 'OK' })
                $nm=[System.IO.Path]::GetFileName($file)
                [void]$fileList.Items.Insert(0,$file)
                [void]$script:GeneratedFiles.Add($file)
                $fileList.SelectedIndex = 0
            } elseif (Test-Path -LiteralPath $file) {
                $corrupt.Add($file)
                [void]$st.Results.Add([pscustomobject]@{ Path = $file; ExitCode = $exitCode; Seed = $thisSeed; Output = 'Image file is corrupt or incomplete (write interrupted?) - not added to the list; the file stays on disk' })
            } else {
                $missing.Add($file)
                [void]$st.Results.Add([pscustomobject]@{ Path = $file; ExitCode = $exitCode; Seed = $thisSeed; Output = 'Image file was not created' })
            }
        }

        $outputText = "Engine: $($job.Engine)`r`nWorking directory: $($job.Root)`r`nExit code: $exitCode`r`n--- STDOUT ---`r`n$stdout`r`n--- STDERR ---`r`n$stderr"
        # v0.3.44: keep every run's raw engine output for the pre-flight VRAM
        # refinement (successes too - past tracked-weights lines are the data).
        [void](Write-SgRunLog $stdout $stderr ([string]$st.EngineCommandLine))
        # Scheduler rejected by the engine (v0.1.86): the engine logs
        # '[E] ... not compatible with X scheduler' and CONTINUES - the
        # saved image can be blank white (verified: ays + dpm++2m). Detect
        # BEFORE the final status message is built, so the rejection is
        # visible there too (v0.3.53: the old post-completion rewrite was
        # a dead assignment - Complete-SgGen had already shown the message).
        $rejectedSched = Get-SgSchedulerReject ($stdout + "`n" + $stderr)
        $finalMsg = $null
        if ($exitCode -ne 0) {
            $sgAccessViolation = ($exitCode -eq -1073741819 -or $exitCode -eq 3221225477)
            if ($sgAccessViolation) {
                $outputText = "ERROR: The graphics engine crashed with a Windows access violation (0xC0000005). This usually means the render exceeded the available VRAM/workspace and the graphics driver terminated the engine.`r`n" + $outputText
                [void](Write-SgErrorLog ("Sootglass graphics-engine crash - batch of {0} image(s) (0xC0000005)" -f $job.Count) $outputText)
                $finalMsg = if ($ok -gt 0) { "Partially completed - $ok of $($job.Count) image(s) generated; the graphics engine then crashed" } else { "Generation failed - the graphics engine ran out of usable VRAM/workspace" }
            } else {
                $outputText = "ERROR: Engine process returned exit code $exitCode.`r`n" + $outputText
                [void](Write-SgErrorLog ("Sootglass generation error - batch of {0} image(s) (exit {1})" -f $job.Count, $exitCode) $outputText)
                $finalMsg = if ($ok -gt 0) { "Partially completed - $ok of $($job.Count) image(s) generated (engine exit $exitCode)" } else { "Generation failed - engine returned exit code $exitCode" }
            }
        } elseif ($corrupt.Count -gt 0) {
            $outputText = ("ERROR: {0} expected image file(s) exist but are CORRUPT or incomplete (the write was interrupted - often a full disk, power loss or antivirus interference). They are NOT in the list; the broken files stay on disk so you can look at them:`r`n" -f $corrupt.Count) + (($corrupt | ForEach-Object { '  ' + $_ }) -join "`r`n") + "`r`n" + $outputText
            [void](Write-SgErrorLog ("Sootglass generation error - {0} of {1} image(s) corrupt/incomplete" -f $corrupt.Count, $job.Count) $outputText)
            $finalMsg = "Partially completed - $ok of $($job.Count) image(s) generated; $($corrupt.Count) corrupt file(s) not listed"
        } elseif ($missing.Count -gt 0) {
            $outputText = ("ERROR: Engine returned exit code 0 but {0} expected image file(s) were not created:`r`n" -f $missing.Count) + (($missing | ForEach-Object { '  ' + $_ }) -join "`r`n") + "`r`n" + $outputText
            [void](Write-SgErrorLog ("Sootglass generation error - {0} of {1} image(s) missing" -f $missing.Count, $job.Count) $outputText)
            $finalMsg = "Partially completed - $ok of $($job.Count) image(s) generated"
        }

        if ($null -eq $finalMsg) { $finalMsg = "Completed - $ok of $($job.Count) image(s) generated" }
        if ($rejectedSched) { $finalMsg = "$finalMsg - scheduler '$rejectedSched' was REJECTED (check the log)" }
        Complete-SgGen $finalMsg
        if ($ok -gt 0) { $log.AppendText("`r`nCompleted. Output folder: $($job.OutputPath)") }
        if ($exitCode -ne 0 -or $missing.Count -gt 0) {
            $log.AppendText("`r`nOne or more images failed. Engine output above; a technical report was saved to the logs folder.")
            # Most common silent failure: the engine dies without any output at
            # very large render sizes (out of GPU/RAM). Give plain guidance.
            # Output is now REALLY captured (background-thread reader). A
            # memory crash is not silent any more - it leaves the whole load
            # log behind. 'Silent death' now means: no [E] error line anywhere
            # in the output (the engine prints [E] for every diagnosed
            # failure), or the last [E] line itself points at memory.
            $engineErrorText = ''
            $errMatches = [regex]::Matches(($stdout + "`n" + $stderr), '(?m)^\[E\][^\r\n]*')
            $hasExplicitError = $errMatches.Count -gt 0
            if ($hasExplicitError) { $engineErrorText = $errMatches[$errMatches.Count - 1].Value.Trim() }
            # Real OOM evidence can sit in a [W] line, not the last [E] one
            # (live case: 'execution engine cannot make enough memory available
            # on CUDA0' followed by [E] 'generate failed'). Match the specific
            # phrases - the generic word 'memory' appears in EVERY run's
            # model-manager log line and would mark everything as OOM.
            $allOutputText = $stdout + "`n" + $stderr
            $budgetFailurePattern = 'cannot make enough memory available|(?:insufficient|not enough|out of|no|lack of)\s+(?:(?:GPU|CUDA|device|video)\s+)?(?:memory|VRAM)|(?:GPU|CUDA|device|video)\s+(?:memory|VRAM)[^\r\n]{0,40}(?:insufficient|not enough|exhausted|out of)|failed to allocate|allocation failed|failed during weight preparation'
            $memoryDeath = -not $hasExplicitError
            if ($hasExplicitError -and ($engineErrorText -match 'memory|allocat|out of mem|OOM' -or $allOutputText -match $budgetFailurePattern)) { $memoryDeath = $true }
            # v0.3.53 (live Vulkan test): the Vulkan engine cannot load the
            # int8-convrot packed diffusion model - 'cannot load component'
            # is a model/engine format mismatch, not an out-of-memory death.
            # Say which side is incompatible instead of the OOM dialog.
            $sgModelCompat = ''
            if ($exitCode -ne 0 -and $allOutputText -match 'cannot load component from') {
                if (([string]$job.Engine) -like '*engines
ulkan\sd-cli.exe*') { $sgModelCompat = 'The Vulkan engine cannot load this model file: its storage format (int8-convrot) is CUDA-specific. Pick the CUDA backend for this model, or install a Vulkan-compatible model variant.' }
            }
            if ($sgModelCompat) {
                $memoryDeath = $false
                $log.AppendText("`r`n$sgModelCompat")
                $sgCompatOwner = $log.FindForm()
                [System.Windows.Forms.MessageBox]::Show($sgCompatOwner, ("$sgModelCompat`r`n`r`nEngine error: " + $engineErrorText), 'Model not compatible with this engine', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            } elseif ($exitCode -ne 0 -and $memoryDeath) {
                $mp = [Math]::Round(([double]$job.Width * [double]$job.Height / 1000000.0), 1)
                $oomHint = "`r`nHint: the engine stopped without finishing"
                if ($engineErrorText) { $oomHint += (" - its last error: {0}" -f $engineErrorText) } else { $oomHint += ' without any error message' }
                $budgetFailure=$allOutputText -match $budgetFailurePattern
                if($budgetFailure){
                    $oomHint += '. The engine reports insufficient GPU memory; the shape error above may be a follow-on failure. Auto-fit should move components that do not fit; if it still fails, reduce image dimensions or test one LoRA at a time.'
                    if([string]$script:Settings.EagerLoad -eq '1'){ $oomHint += ' Eager load is on; turning it off under Advanced tuning may also reduce memory pressure.' }
                    $selectedLoras=@([string]$script:Settings.LoraSelection -split '\|' | Where-Object { $_ -match '^[^:]+:' })
                    if($selectedLoras.Count -gt 1){ $oomHint += ' If it still fails, test one LoRA at a time or reduce image dimensions.' }
                    else { $oomHint += ' If it still fails, reduce image dimensions or use a faster render size.' }
                } else {
                    $oomHint += (". At {0} x {1} ({2} MP, {3} steps) the most common cause is running out of GPU or system memory. Try a smaller size or a fast speed mode (which renders small and enlarges)." -f $job.Width, $job.Height, $mp, $job.Steps)
                }
                $log.AppendText($oomHint)
                if($budgetFailure -and -not $st.VramHintShown){
                    $st.VramHintShown=$true
                    $oomDialog='The engine ran out of GPU memory while preparing this image.'
                    $autoFitEnabled=[string]$script:Settings.AutoFit -eq '1'
                    if($autoFitEnabled){ $oomDialog+="`r`n`r`nAuto-fit is enabled. The engine keeps what fits on the GPU and moves only components that do not. If it still fails, reduce image dimensions or test one LoRA at a time." }
                    else { $oomDialog+="`r`n`r`nEnable Auto-fit in Generation options > Speed & memory. It keeps the selected backend and moves only components that do not fit into available memory." }
                    if([string]$script:Settings.EagerLoad -eq '1'){ $oomDialog+="`r`n`r`nEager load is on; turning it off under Advanced tuning may also help." }
                    $selectedLoras=@([string]$script:Settings.LoraSelection -split '\|' | Where-Object { $_ -match '^[^:]+:' })
                    if($selectedLoras.Count -gt 1){ $oomDialog+="`r`n`r`nIf it still fails, try one LoRA at a time or reduce image dimensions." }
                    else { $oomDialog+="`r`n`r`nIf it still fails, reduce image dimensions or use a faster render size." }
                    $dlgOwner=$log.FindForm()
                    [System.Windows.Forms.MessageBox]::Show($dlgOwner,$oomDialog,'Not enough GPU memory',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
                }
            }
        }
        # Scheduler rejected by the engine (v0.1.86): the engine logs
        # '[E] ... not compatible with X scheduler' and CONTINUES - the
        # saved image can be blank white (verified: ays + dpm++2m). Exit
        # code and file count look normal, so this must be checked on its
        # own - otherwise the user silently gets a blank picture.
        if ($rejectedSched) {
            $log.AppendText(("`r`nWARNING: the engine REJECTED the scheduler '{0}' and rendered WITHOUT it - the saved image(s) can be BLANK or wrong. Pick a different scheduler in Generation options (verified working on this model with all samplers: karras, discrete, exponential, sgm_uniform, simple, smoothstep, kl_optimal, logit_normal, beta, flux, bong_tangent, ltx2, flux2; note: 'ays' fails with second-order samplers like dpm++2m)." -f $rejectedSched))
            [void](Write-SgErrorLog ('Sootglass scheduler rejected by engine - ' + $rejectedSched) ($stdout + "`n" + $stderr))
        }
        # Record the measured speed for the benchmark system (actual seconds
        # per image, from the live per-image durations) AND the integrated
        # energy for the power ledger (v0.1.87: session / day / all time).
        try {
            $bmAvg = $null
            if ($st.ImageDurations.Count -gt 0) { $bmAvg = (($st.ImageDurations | Measure-Object -Average).Average) }
            if ($ok -gt 0 -and $bmAvg) { Add-SgBenchmarkEntry -Job $job -SecondsPerImage ([double]$bmAvg) -Images ([int]$ok) }
        } catch {}
        try {
            # Energy ledger: the integrated draw of THIS engine run (measured
            # via nvidia-smi where available, TDP estimate otherwise). The
            # run counts once even when 0 images landed - the GPU still drew
            # the power.
            $pSec = [double]$st.PowerSeconds; $pJ = [double]$st.PowerJoules; $pMJ = [double]$st.PowerMeasuredJoules
            if ($pSec -gt 0.5 -and $pJ -gt 0) {
                Add-SgEnergyUsage -Joules $pJ -MeasuredJoules $pMJ -Seconds $pSec -Images ([int]$ok)
                $pMethod = if ($st.PowerSmi -and $pMJ -gt 0) { 'measured (nvidia-smi)' } else { 'estimated from the GPU rating' }
                $log.AppendText(("`r`nPower: this run used about {0:N2} kWh of GPU power over {1} ({2}; day and all-time totals in the Benchmarks dialog)." -f ($pJ / 3600000.0), (Format-SgDuration $pSec), $pMethod))
            }
        } catch {}
        $batchTimeText = ''
        if ($st.JobStartedAt) { $batchTimeText = ' | total time ' + (Format-SgDuration ((Get-Date) - $st.JobStartedAt).TotalSeconds) }
        # v0.3.45 (user): keep the per-image speed visible after the batch -
        # average wall time per image and the sampling rate in it/s.
        try {
            $timingOk=@($st.ImageTimings.Values | Where-Object { $_.SamplingSec -gt 0 })
            if($timingOk.Count -gt 0){
                $avgWall=($st.ImageTimings.Values | Measure-Object WallSec -Average).Average
                $avgIts=($timingOk | ForEach-Object { [int]$job.Steps/[double]$_.SamplingSec } | Measure-Object -Average).Average
                $batchTimeText += (' | avg {0}s per image, ~{1} it/s sampling' -f ([math]::Round($avgWall,1)),[math]::Round($avgIts,2))
            }
        } catch {}
        # The log is a persistent record: the total time stays here after the
        # status line moves on (user: the time taken was lost when done).
        $log.AppendText("`r`n--- Batch finished | exit $exitCode | $ok of $($job.Count) image(s)$batchTimeText ---`r`n$outputText`r`n")
        # Continue any pending queued run (benchmark) unless the user cancelled.
        if (-not $st.CancelRequested) { Start-SgNextBench } else { $script:BenchQueue.Clear(); $script:BenchTotal = 0; $script:BenchStartedAt = $null }
    }

    function Start-SgGeneration {
        param($Job)
        if ($script:GenState.IsRunning) { return }
        # v0.3.53: the self-update download pumps DoEvents on the UI thread
        # - the old Generate/Save buttons stayed clickable and could nest a
        # generation INSIDE the update flow. Block it while an update runs.
        if ($script:SgSelfUpdateBusy) {
            $log.AppendText("`r`nA Sootglass update is downloading - wait for it to finish (or cancel it in the update window) before generating.")
            $status.Text = 'Update in progress - generation blocked'
            return
        }
        # v0.3.53: the two gate checks now live in ONE shared helper
        # (Get-SgPromptBlockReason) used by this window AND the generation
        # dialog - the copies could drift apart.
        $sgBlockReason = Get-SgPromptBlockReason ([string]$Job.Prompt)
        if ($sgBlockReason -eq 'MINOR_SAFETY') {
            $log.AppendText("`r`nBlocked: prompts sexualizing minors cannot be generated. If this refers to an adult teen, explicitly state 18+ in the prompt.")
            $status.Text = 'Blocked: identify the adult subject as 18+'
            $generate.Enabled = $true
            $cancel.Enabled = $false
            return
        }
        if ($sgBlockReason -eq 'CONTENT_FILTER') {
            $log.AppendText("`r`nThe optional content filter blocked this prompt. Disable it in Generation settings to allow general adult content.")
            $status.Text = 'Blocked by optional content filter'
            $generate.Enabled = $true
            $cancel.Enabled = $false
            return
        }
        # A raw Vulkan access violation is a much worse user experience than
        # an honest pre-flight refusal. This boundary is based on the LIVE
        # full-BF16 Vulkan result: 1024 square completed, 2048 square crashed.
        # v0.3.57: Auto-fit does component placement (see --auto-fit) and a live
        # 4K BF16 Vulkan generation completed - the old size cap must not fire.
        if (([string]$script:Settings.AutoFit -ne '1') -and (Test-SgVulkanBf16RenderLimit ([string]$Job.Backend) ([string]$Job.Llm) ([int]$Job.Width) ([int]$Job.Height) ([string]$Job.SpeedMode))) {
            $sgLimitMP = [Math]::Round((Get-SgRenderMP ([int]$Job.Width) ([int]$Job.Height) ([string]$Job.SpeedMode)),2)
            $sgLimitMsg = "This full-BF16 Vulkan render needs about $sgLimitMP megapixels of engine workspace. On a 12 GB card the diffusion model already uses about 9.7 GiB, and this size can crash the Vulkan driver instead of returning a clean memory error.`r`n`r`nUse 1024 x 1024 or smaller, or choose a faster render mode so the engine renders a smaller draft and enlarges it afterward."
            $log.AppendText("`r`nGeneration blocked before launch: $sgLimitMsg")
            $status.Text = 'Render blocked: full-BF16 Vulkan needs a smaller engine workspace'
            [System.Windows.Forms.MessageBox]::Show($log.FindForm(),$sgLimitMsg,'Render too large for this Vulkan configuration',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            return
        }
        # v0.3.43 PRE-FLIGHT VRAM CHECK: before the engine launches, compare
        # the real on-disk sizes of the selected diffusion model + LLM against
        # the VRAM that is actually free right now (nvidia-smi, one-shot
        # query, ~0.3 s). Auto-fit owns component placement, so a paper
        # estimate of the complete model pair is not a reliable failure
        # prediction. Only warn when Auto-fit is explicitly disabled.
        try {
            $smiExe = Get-SgNvidiaSmiPath
            $plannedMB = 0L; $sizesKnown = $true
            $modelLeaves = @()
            foreach ($mpf in @([string]$Job.Diffusion, [string]$Job.Llm)) {
                try {
                    $plannedMB += [Math]::Round((Get-Item -LiteralPath $mpf -ErrorAction Stop).Length / 1MB)
                    $modelLeaves += (Split-Path -Leaf $mpf)
                } catch { $sizesKnown = $false; break }
            }
            # v0.3.44 refinement: prefer the engine's own measured figure. If a
            # past run loaded this exact diffusion+LLM pair, its 'tracked
            # weights' line tells us what REALLY fit into VRAM - use that when
            # it exceeds the raw file-size estimate instead of under-warning.
            if ($sizesKnown -and $modelLeaves.Count -eq 2) {
                try {
                    $trackedMB = Get-SgTrackedWeightsMB $modelLeaves
                    if ($trackedMB -gt $plannedMB) {
                        $plannedMB = [long]$trackedMB
                        $log.AppendText(("`r`nPre-flight: a past run put about {0} GB of weights into VRAM with these exact models; using the measured figure instead of the file-size estimate." -f ([Math]::Round($trackedMB / 1024.0, 1)))) | Out-Null
                    }
                } catch {}
            }
            $llmName = try { (Split-Path -Leaf $Job.Llm) } catch { '' }
            $bf16Pair = ($llmName -like '*BF16*')
            # v0.3.47 (live 2026-11-28): LoRAs used to be merged into the model
            # immediately, and a 297 MB edit LoRA needed ~1.9 GB of extra
            # weight-prep memory. That is why the same model pair passed
            # without a LoRA and died with one. The run path now applies LoRAs
            # at runtime; that path adds only a small fixed overhead, so
            # charging 8x the file size would warn about a failure that no
            # longer happens. Only LoRAs the run path will really send count,
            # and the 8x estimate is kept for the explicit 'immediately' mode.
            $pfLoraInfo = Get-SgActiveLoraInfo
            $pfLoraFiles = @($pfLoraInfo.Files)
            $pfLoraMode = Get-SgLoraApplyMode
            $pfLoraSurchargeMB = [long]0
            if ($sizesKnown -and $pfLoraFiles.Count -gt 0) {
                if ($pfLoraMode -eq 'at_runtime') {
                    $pfLoraSurchargeMB = [long]256
                } else {
                    $pfLoraFileMB = [Math]::Round(([double]$pfLoraInfo.Bytes / 1MB), 0)
                    $pfLoraSurchargeMB = [long][Math]::Max(1024, [Math]::Round($pfLoraFileMB * 8))
                }
                $plannedMB += $pfLoraSurchargeMB
            }
            # v0.3.46 fix (2026-11-27, user report): the warning used to pop
            # before EVERY generation once the weights exceeded free VRAM +
            # margin on paper - regardless of render size - even though past
            # runs with the exact same models completed. Skip the warning
            # when a past run log PROVES the pair completed here, or when
            # --max-vram graph cutting is configured (the engine then
            # streams the weights to a budget instead of pinning them).
            # v0.3.47: the proof now also has to include the selected LoRAs.
            $pfProven = Test-SgModelPairProven $modelLeaves $pfLoraFiles
            $pfMaxVramCut = -not [string]::IsNullOrWhiteSpace([string]$script:Settings.MaxVram)
            if ($pfProven) {
                $pfProofWhat = if ($pfLoraFiles.Count -gt 0) { 'models and LoRAs' } else { 'models' }
                $log.AppendText(("`r`nPre-flight: a past run with these exact {0} completed and saved its image - skipping the VRAM warning." -f $pfProofWhat)) | Out-Null
            } elseif ($pfMaxVramCut) {
                $log.AppendText("`r`nPre-flight: Max VRAM graph cutting is configured - skipping the VRAM warning.") | Out-Null
            }
            if ($smiExe -and $sizesKnown -and [string]$script:Settings.AutoFit -ne '1' -and -not $pfProven -and -not $pfMaxVramCut) {
                $smiOut = & $smiExe --query-gpu=memory.free --format=csv,noheader,nounits 2>$null
                $freeMB = 0
                $firstLine = @($smiOut | Select-Object -First 1)
                if ($firstLine -and [int]::TryParse(([string]$firstLine).Trim(), [ref]$freeMB) -and $freeMB -gt 0) {
                    $pfPlanned = [Math]::Round($plannedMB / 1024.0, 1)
                    $pfFree = [Math]::Round($freeMB / 1024.0, 1)
                    if (($plannedMB + 512) -gt $freeMB) {
                        $pfWhat = 'selected models'
                        if ($pfLoraFiles.Count -gt 0) {
                            $pfWhat = "selected models plus $($pfLoraFiles.Count) LoRA(s)"
                            if ($pfLoraMode -eq 'at_runtime') {
                                $log.AppendText(("`r`nPre-flight: LoRA runtime apply is on - only a small fixed overhead is counted (the LoRA file(s) total {0} MB)." -f ([Math]::Round($pfLoraInfo.Bytes / 1MB, 0)))) | Out-Null
                            } else {
                                $log.AppendText(("`r`nPre-flight: about {0} GB of this estimate is extra LoRA memory (the LoRA file(s) total {1} MB)." -f ([Math]::Round($pfLoraSurchargeMB / 1024.0, 1)), [Math]::Round($pfLoraInfo.Bytes / 1MB, 0))) | Out-Null
                            }
                        }
                        $log.AppendText(("`r`nPre-flight: the {0} need about {1} GB but only {2} GB of VRAM is free right now." -f $pfWhat, $pfPlanned, $pfFree))
                        $pfOwner = $log.FindForm()
                        $pfMsg = "The {0} need about {1} GB of VRAM, but only {2} GB is free right now.`r`n`r`nAuto-fit is disabled, so the engine may run out of GPU memory before producing an image.`r`n`r`nEnable Auto-fit and generate now? It keeps the selected backend and moves only components that do not fit into available memory." -f $pfWhat, $pfPlanned, $pfFree
                        $pfChoice = [System.Windows.Forms.MessageBox]::Show($pfOwner, $pfMsg, 'Generation may not fit in VRAM', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                        if ($pfChoice -eq [System.Windows.Forms.DialogResult]::Yes) {
                            $script:Settings.AutoFit = '1'
                            if (Save-Settings) {
                                $log.AppendText("`r`nAuto-fit enabled and saved for future generations.")
                            } else {
                                $log.AppendText("`r`nNote: Auto-fit was enabled for this run but could not be saved to settings.")
                            }
                            # Restart the SAME job with the new flag. Auto-fit is
                            # now enabled, so the pre-flight passes on re-entry.
                            Start-SgGeneration $Job
                            return
                        }
                        $log.AppendText("`r`nContinuing without Auto-fit as requested.")
                    }
                }
            }
            # v0.3.57 (user: 'oom, gpu memory free at launch 1 MiB'): when
            # Auto-fit is ON the old warning branch never ran, and a leftover
            # engine process / other GPU app can genuinely occupy ~all VRAM
            # (the run then OOMs at the workspace check even at 512 square).
            # Say so BEFORE launching instead of failing cryptically later.
            if ([string]$script:Settings.AutoFit -eq '1') {
                try {
                    $smiExeFree = Get-SgNvidiaSmiPath
                    $afFreeMib = 0
                    if ($smiExeFree -and (Test-Path -LiteralPath $smiExeFree -PathType Leaf)) {
                        $afOut = & $smiExeFree --query-gpu=memory.free --format=csv,noheader,nounits 2>$null
                        if ($afOut) { [void][int]::TryParse(([string]@($afOut | Select-Object -First 1)).Trim(), [ref]$afFreeMib) }
                    }
                    if ($afFreeMib -gt 0 -and $afFreeMib -lt 2500) {
                        # A dying engine (the previous bench item) or a compacting
                        # driver releases VRAM asynchronously - re-sample for up
                        # to 7 s before declaring the card occupied (10 s rule).
                        for($afWait=0;$afWait -lt 6 -and $afFreeMib -lt 2500;$afWait++){
                            Start-Sleep -Seconds 1
                            $afOut = & $smiExeFree --query-gpu=memory.free --format=csv,noheader,nounits 2>$null
                            if($afOut){ [void][int]::TryParse(([string]@($afOut | Select-Object -First 1)).Trim(), [ref]$afFreeMib) }
                        }
                        $log.AppendText("`r`nGPU memory: $afFreeMib MiB free after waiting for the previous engine to release VRAM.")
                    }
                    if ($afFreeMib -gt 0 -and $afFreeMib -lt 2500) {
                        $afOwner = $log.FindForm()
                        $afMsg = "Only $afFreeMib MiB of GPU memory is free right now - almost the whole card is occupied by something else (a leftover engine process or another GPU app).`r`n`r`nA render would fail with out-of-memory even at small sizes.`r`n`r`nCheck GPU apps and press OK to continue anyway, or Cancel to stop before launching the engine.`r`n(Options > Benchmarks shows GPU usage; Task Manager > Performance > GPU lists per-process VRAM.)"
                        $afChoice = [System.Windows.Forms.MessageBox]::Show($afOwner,$afMsg,'GPU almost fully occupied',[System.Windows.Forms.MessageBoxButtons]::OKCancel,[System.Windows.Forms.MessageBoxIcon]::Warning)
                        if ($afChoice -ne [System.Windows.Forms.DialogResult]::OK) {
                            $log.AppendText("`r`nGeneration stopped before launch: only $afFreeMib MiB of GPU memory is free.")
                            Complete-SgGen -FinalStatus 'Generation stopped before launch (GPU memory occupied).'
                            return
                        }
                        $log.AppendText("`r`nWARNING: launching with only $afFreeMib MiB of free GPU memory (user chose to continue).")
                    }
                } catch {}
            }
        } catch {}

        $script:GenState.IsRunning = $true
        $script:GenState.CancelRequested = $false
        # v0.3.45: a deferred OOM auto-retry must NOT reset the hint guard,
        # otherwise a failing rerun re-pops the dialog forever (infinite
        # generate->OOM->dialog loop). Any non-retry start resets it.
        if($script:SgOomRetryPending){ $script:SgOomRetryPending=$false } else { $script:GenState.VramHintShown = $false }
        $script:GenState.Job = $Job
        $script:GenState.Results = New-Object System.Collections.ArrayList
        $script:GenState.Process = $null
        $script:GenState.CurrentFile = $null
        $script:GenState.CurrentImageIndex = 0
        $script:GenState.CurrentImageSeed = 0
        $script:GenState.ImageStartedAt = $null
        $script:GenState.JobStartedAt = Get-Date
        # Images already processed live (upscaled + registered) while the
        # engine kept rendering; the batch-end pass skips these.
        $script:GenState.LiveCompletedImages = New-Object System.Collections.ArrayList
        # v0.3.9 per-image engine runs: one process renders ONE image, the
        # file is saved the moment it is done. BatchIndex = image rendering
        # now (1-based); SkippedImages = indices abandoned via Skip;
        # OutputPattern = one filename pattern shared by the whole job.
        $script:GenState.BatchIndex = 0
        $script:GenState.PassTwoActive = $false
        $script:GenState.SkippedImages = New-Object System.Collections.ArrayList
        $script:GenState.SkipRequested = $false
        $stamp39 = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
        $script:GenState.OutputPattern = Join-Path $Job.OutputPath ("Sootglass_{0}_%02d.png" -f $stamp39)
        $script:GenState.EtaShown = $null
        $script:GenState.EtaUpdatedAt = $null
        # Seed the ETA from the benchmark store so it is meaningful from the
        # first second (falls back to 'ETA calculating' when no data exists).
        $script:GenState['PredictedPerImage'] = $null
        # Power meter state: reset per job, and resolve the measurement tool
        # once per run (nvidia-smi when present, TDP estimate otherwise).
        $script:GenState.PowerJoules = 0.0; $script:GenState.PowerMeasuredJoules = 0.0; $script:GenState.PowerSeconds = 0.0
        $script:GenState.PowerLastSample = Get-Date; $script:GenState.PowerLastW = 250.0; $script:GenState.PowerLastMeasured = $false
        $script:GenState.PowerSmi = Get-SgNvidiaSmiPath
        $gpuNameEst = ''; try { $g0est = @($script:Inventory | Where-Object { -not $_.IsVirtual } | Select-Object -First 1); if ($g0est) { $gpuNameEst = [string]$g0est.Name } } catch {}
        $script:GenState.PowerEstimateW = Get-SgPowerEstimateWatts (Get-SgGpuTdp $gpuNameEst)
        try {
            $bmEst = Get-SgBenchmarkEstimate ([int]$Job.Width) ([int]$Job.Height) ([string]$Job.SpeedMode) ([int]$Job.Steps) ($null -ne $Job.InitImage) ([bool]($null -ne $Job.ReferenceImage))
            if ($bmEst) {
                $script:GenState['PredictedPerImage'] = [double]$bmEst.Sec
            }
        } catch {}

        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 400
        $timer.Add_Tick({ On-SgGenTimerTick })
        $script:GenState.Timer = $timer
        $timer.Start()

        $generate.Enabled = $false
        $cancel.Enabled = $true
        $btnPause.Enabled = $true; $btnPause.Text = '&Pause'
        $btnSkip.Enabled = $true
        # v0.3.45: per-batch reset - the previous batch's per-image durations
        # would otherwise pollute this batch's ETA until new samples land.
        try { $script:GenState.ImageDurations.Clear() } catch {}
        try { $script:GenState.ImageTimings.Clear() } catch {}
        $log.Clear()
        # Keep the existing file list: it is the full history of generated
        # files (populated at startup). New images are appended as they land.
        $status.Text = 'Starting engine...'
        # Progress bar: marquee until the engine reports the first step.
        $prog.Value = 0
        $prog.Style = 'Marquee'
        $prog.Visible = $true

        Start-SgBatchEngine
    }


    function Get-SgSchedulerReject([string]$EngineOutput) {
        # The engine REJECTS an unsupported scheduler with an [E] line and
        # then CONTINUES RENDERING - the result can be a blank white image
        # (verified: --scheduler ays + --sampling-method dpm++2m rendered a
        # fully white 480 x 270 file, exit code 0). Detect the line so the
        # user is told instead of silently getting garbage. Returns the
        # rejected scheduler name, or $null when the output is clean.
        if (-not $EngineOutput) { return $null }
        $m = [regex]::Match($EngineOutput, '(?m)^\[E\][^\r\n]*not compatible with ([A-Za-z0-9_]+) scheduler')
        if ($m.Success) { return $m.Groups[1].Value }
        return $null
    }
    function Remove-SgSelectedFiles([bool]$All) {
        # Deletes images (and their sidecars) from disk and the list: either
        # the multi-selection (Ctrl+click / Shift+click) or ALL files at once.
        # One confirmation for the whole batch - no per-file prompts.
        $files=@()
        if($All){ foreach($it in @($fileList.Items)){ $files+=[string]$it } }
        else {
            foreach($idx in @($fileList.SelectedIndices)){ $files+=[string]$fileList.Items[$idx] }
            if($files.Count -eq 0 -and [string]$script:SelectedFile){ $files=@([string]$script:SelectedFile) }
        }
        $files=@($files | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })
        if($files.Count -eq 0){ [System.Windows.Forms.MessageBox]::Show('Select a file in Generated Files first (Ctrl+click or Shift+click for several).','Delete files')|Out-Null;return }
        $totalBytes=0
        foreach($f in $files){ try { $totalBytes+=(Get-Item -LiteralPath $f).Length; $side=Get-SgSidecarReadPath $f; if(Test-Path -LiteralPath $side){ $totalBytes+=(Get-Item -LiteralPath $side).Length } } catch {} }
        $nameLine=if($files.Count -eq 1){$files[0]}else{($files[0]+'  ... and '+($files.Count-1)+' more')}
        $answer=[System.Windows.Forms.MessageBox]::Show(("Delete {0} image(s) permanently?`r`n{1}`r`n`r`nAbout {2} MB will be freed (images + sidecars).`r`nThis cannot be undone." -f $files.Count,$nameLine,[Math]::Round($totalBytes/1MB,1)),'Delete files',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
        if($answer -ne [System.Windows.Forms.DialogResult]::Yes){return}
        # Release the preview first so no file is held open while deleting.
        try { $old=$preview.Image; $preview.Image=$null; if($old){ $old.Dispose() } } catch {}
        $deleted=0; $failed=0
        foreach($f in $files){
            try {
                Remove-Item -LiteralPath $f -Force
                # The sidecar may sit in the metadata subfolder (new) or next
                # to the image (older versions) - clean up both locations.
                foreach($side in @((Get-SgSidecarPath $f),([System.IO.Path]::ChangeExtension($f,'.json')))){
                    if(Test-Path -LiteralPath $side){ try { Remove-Item -LiteralPath $side -Force } catch {} }
                }
                $idx=-1; for($i=0;$i -lt $fileList.Items.Count;$i++){ if([string]$fileList.Items[$i] -eq $f){ $idx=$i; break } }
                if($idx -ge 0){ $fileList.Items.RemoveAt($idx) }
                [void]$script:GeneratedFiles.Remove($f)
                $deleted++
            } catch { $failed++ }
        }
        $script:SelectedFile=$null
        # User request: after a delete the preview goes BLANK - the deleted
        # picture must not stay on screen, and no other image is auto-shown.
        try { $old=$preview.Image; $preview.Image=$null; if($old){ $old.Dispose() } } catch {}
        $fileList.ClearSelected()
        $status.Text=('Deleted {0} file(s).{1}' -f $deleted,$(if($failed){' '+$failed+' could not be deleted.'}else{''}))
    }

    function Show-SgImageInfo {
        # Shows what is stored for the selected image: prompt (decrypted only
        # when the history code was entered), negative prompt, seed, size,
        # steps, CFG, speed mode, sampler, scheduler and origin. Read-only.
        $selFile = [string]$script:SelectedFile
        if (-not $selFile -or -not (Test-Path -LiteralPath $selFile -PathType Leaf)) {
            [System.Windows.Forms.MessageBox]::Show('Select a file in Generated Files first (left-click it), then right-click again.','Image info')|Out-Null;return
        }
        $imgW=0; $imgH=0
        try { $img=[System.Drawing.Image]::FromFile($selFile); $imgW=$img.Width; $imgH=$img.Height; $img.Dispose() } catch {}
        $prompt=''; $promptLockedNote=''; $neg=''; $negLockedNote=''
        $lines=New-Object System.Collections.Generic.List[string]
        $lines.Add(('File: ' + [System.IO.Path]::GetFileName($selFile)))
        if($imgW -gt 0){ $lines.Add(('Size: ' + $imgW + ' x ' + $imgH)) }
        $side=Get-SgSidecarReadPath $selFile
        if (Test-Path -LiteralPath $side -PathType Leaf) {
            try {
                $sc = Get-Content -LiteralPath $side -Raw | ConvertFrom-Json
                if ($null -ne $sc.Seed) { $lines.Add(('Seed: ' + [string]$sc.Seed)) }
                $setLine=''
                if ($null -ne $sc.Steps) { $setLine=('steps ' + [string]$sc.Steps) }
                if ($null -ne $sc.CfgScale) { if($setLine){$setLine+=', '}; $setLine+=('CFG ' + [string]$sc.CfgScale) }
                if ($sc.Sampler) { $setLine+=(', sampler ' + [string]$sc.Sampler) }
                if ($sc.Scheduler) { $setLine+=(', scheduler ' + [string]$sc.Scheduler) }
                if ($setLine) { $lines.Add(('Settings: ' + $setLine)) }
                $speedLine=''
                if ($sc.SpeedMode) { $speedLine=('Speed mode: ' + [string]$sc.SpeedMode) }
                if ($sc.UpscaledFrom) { $speedLine+=(' (rendered small, enlarged: ' + [string]$sc.UpscaledFrom + ')') }
                if ($speedLine) { $lines.Add($speedLine) }
                if ($sc.ReferenceImage) {
                    $lines.Add(('Origin: reference edit of ' + [string]$sc.ReferenceImage + ' (face, identity and framing kept; prompt described the change)'))
                } elseif ($sc.InitImage) {
                    if ($sc.InitMask) {
                        if ($sc.InitMaskMode -eq 'subject') {
                            $lines.Add(('Origin: inpaint of ' + [string]$sc.InitImage + ' (mask ' + [string]$sc.InitMask + ', strength ' + $(if($sc.InitStrength){[string]$sc.InitStrength}else{'?'}) + ', subject CHANGED, rest kept)'))
                        } elseif ($sc.InitMaskMode -eq 'painted') {
                            $lines.Add(('Origin: inpaint of ' + [string]$sc.InitImage + ' (painted area changed, rest kept pixel-exact, strength ' + $(if($sc.InitStrength){[string]$sc.InitStrength}else{'?'}) + ')'))
                        } else {
                            $lines.Add(('Origin: inpaint of ' + [string]$sc.InitImage + ' (mask ' + [string]$sc.InitMask + ', strength 1, subject kept, scene repainted)'))
                        }
                    } elseif ($sc.InitMaskMode -eq 'all') {
                        $lines.Add(('Origin: layout img2img of ' + [string]$sc.InitImage + ' (full repaint' + $(if($sc.InitStrength){', strength ' + [string]$sc.InitStrength}) + ')'))
                    } else {
                        $lines.Add(('Origin: improved copy of ' + [string]$sc.InitImage + $(if($sc.InitStrength){' (image-to-image strength ' + [string]$sc.InitStrength + ')'}else{''})))
                    }
                } else {
                    $lines.Add('Origin: original generation')
                }
                if ($sc.GeneratedAt) { $lines.Add(('Created: ' + [string]$sc.GeneratedAt)) }
                if ($sc.Model) { $lines.Add(('Model: ' + [string]$sc.Model)) }
                if ($null -ne $sc.TotalSeconds) { $timingLine=('Time: ' + [string]$sc.TotalSeconds + ' s engine wall time') }
                if ($null -ne $sc.SamplingSeconds) { $timingLine=('Time: ' + [string]$sc.SamplingSeconds + ' s sampling') }
                if ($null -ne $sc.ItPerSec) { $timingLine+=(', ~' + [string]$sc.ItPerSec + ' it/s') }
                if ($timingLine) { $lines.Add($timingLine) }
                if ($sc.PromptProtected) {
                    if (-not $script:HistoryLocked -and $script:HistoryPassphrase) {
                        try { $p = Unprotect-SgPayload ([string]$sc.PromptProtected) $script:HistoryPassphrase; if ($p) { $prompt=[string]$p } else { $promptLockedNote='(encrypted - the history code did not unlock it)' } } catch { $promptLockedNote='(encrypted - enter your history code in Sootglass to see the prompt)' }
                    } else {
                        $promptLockedNote='(encrypted - enter your history code in Sootglass to see the prompt)'
                    }
                } elseif ($sc.Prompt) {
                    # Plain sidecar prompt (no code entered when the image was made).
                    $prompt=[string]$sc.Prompt
                } else {
                    $promptLockedNote='(not saved - history was locked or no history code was active when this image was created)'
                }
                if ($sc.NegativePromptProtected) {
                    if (-not $script:HistoryLocked -and $script:HistoryPassphrase) {
                        try { $np = Unprotect-SgPayload ([string]$sc.NegativePromptProtected) $script:HistoryPassphrase; if ($np) { $neg=[string]$np } } catch {}
                    }
                    if (-not $neg) { $negLockedNote='(encrypted - enter your history code in Sootglass to see the negative prompt)' }
                } elseif ($sc.NegativePrompt) {
                    # v0.3.47 fix (user: 'negative prompt is set, but image info
                    # says (none)'): with no history code the sidecar stores a
                    # PLAIN NegativePrompt, and this reader only looked at the
                    # encrypted field. Read the plain field too.
                    $neg=[string]$sc.NegativePrompt
                }
            } catch {
                $lines.Add('Info file could not be read: ' + $_.Exception.Message)
            }
        } else {
            $lines.Add('No info file (.json) was found for this image (Sootglass stores them in the metadata subfolder of the output folder).')
        }
        $g=New-Object System.Windows.Forms.Form
        $g.Text='Image info'; $g.Size=New-Object System.Drawing.Size(660,540); $g.StartPosition='CenterParent'; $g.FormBorderStyle='FixedDialog'; $g.MaximizeBox=$false; $g.MinimizeBox=$false; $g.KeyPreview=$true
        $g.BackColor=[System.Drawing.Color]::FromArgb(18,22,31); $g.ForeColor=[System.Drawing.Color]::FromArgb(230,236,245); $g.Font=New-Object System.Drawing.Font('Segoe UI',9)
        $lp=New-Object System.Windows.Forms.Label; $lp.Text='Prompt used for this image'; $lp.Location=New-Object System.Drawing.Point(12,10); $lp.Size=New-Object System.Drawing.Size(400,18); $lp.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($lp)
        $pBox=New-Object System.Windows.Forms.TextBox; $pBox.AccessibleName='Prompt used for this image'; $pBox.TabIndex=0; $pBox.Multiline=$true; $pBox.ReadOnly=$true; $pBox.ScrollBars='Vertical'; $pBox.WordWrap=$true; $pBox.Text=$(if($prompt){$prompt}else{$promptLockedNote}); $pBox.Location=New-Object System.Drawing.Point(12,30); $pBox.Size=New-Object System.Drawing.Size(620,120); $pBox.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $pBox.ForeColor=$cText; $pBox.BorderStyle='FixedSingle'; $g.Controls.Add($pBox)
        $ln=New-Object System.Windows.Forms.Label; $ln.Text='Negative prompt'; $ln.Location=New-Object System.Drawing.Point(12,158); $ln.Size=New-Object System.Drawing.Size(400,18); $ln.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($ln)
        $nBox=New-Object System.Windows.Forms.TextBox; $nBox.AccessibleName='Negative prompt'; $nBox.TabIndex=1; $nBox.Multiline=$true; $nBox.ReadOnly=$true; $nBox.ScrollBars='Vertical'; $nBox.WordWrap=$true; $nBox.Text=$(if($neg){$neg}elseif($negLockedNote){$negLockedNote}else{'(none)'}); $nBox.Location=New-Object System.Drawing.Point(12,178); $nBox.Size=New-Object System.Drawing.Size(620,48); $nBox.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $nBox.ForeColor=$cText; $nBox.BorderStyle='FixedSingle'; $g.Controls.Add($nBox)
        $ls=New-Object System.Windows.Forms.Label; $ls.Text='Settings and origin (also stored in the metadata subfolder of the output folder)'; $ls.Location=New-Object System.Drawing.Point(12,234); $ls.Size=New-Object System.Drawing.Size(560,18); $ls.ForeColor=[System.Drawing.Color]::FromArgb(145,161,185); $g.Controls.Add($ls)
        $sBox=New-Object System.Windows.Forms.TextBox; $sBox.AccessibleName='Image settings and origin'; $sBox.TabIndex=2; $sBox.Multiline=$true; $sBox.ReadOnly=$true; $sBox.ScrollBars='Vertical'; $sBox.Text=($lines -join "`r`n"); $sBox.Location=New-Object System.Drawing.Point(12,254); $sBox.Size=New-Object System.Drawing.Size(620,190); $sBox.BackColor=[System.Drawing.Color]::FromArgb(16,21,30); $sBox.ForeColor=$cText; $sBox.BorderStyle='FixedSingle'; $g.Controls.Add($sBox)
        $copyBtn=New-Object System.Windows.Forms.Button; $copyBtn.AccessibleName='Copy image prompt to clipboard'; $copyBtn.TabIndex=3; $copyBtn.Text='Copy prompt'
        # v0.3.46 tooltip audit: image info copy button.
        $iiTip=New-Object System.Windows.Forms.ToolTip; $iiTip.AutoPopDelay=300000; $iiTip.InitialDelay=300; Add-SgTipDispose $iiTip $copyBtn
        $iiTip.SetToolTip($copyBtn,'Copy the prompt (and negative prompt) of this image to the clipboard.'); $copyBtn.Location=New-Object System.Drawing.Point(400,456); $copyBtn.Size=New-Object System.Drawing.Size(110,30); $copyBtn.Enabled=[bool]$prompt; $g.Controls.Add($copyBtn)
        $closeBtn=New-Object System.Windows.Forms.Button; $closeBtn.Text='Close'; $closeBtn.Location=New-Object System.Drawing.Point(522,456); $closeBtn.Size=New-Object System.Drawing.Size(110,30); $g.Controls.Add($closeBtn)
        # v0.3.53: the tooltip promises prompt AND negative prompt - deliver it.
        $copyBtn.Add_Click({ if($prompt){ try { [System.Windows.Forms.Clipboard]::SetText($(if($neg){ $prompt+"`r`n`r`nNegative prompt:`r`n"+$neg } else { $prompt })) } catch {} } })
        $closeBtn.TabIndex=4
        $closeBtn.Add_Click({ $g.Close() })
        $g.AcceptButton=$closeBtn; $g.CancelButton=$closeBtn
        try { $g.ShowDialog()|Out-Null } finally { try { $g.Dispose() } catch {} }
    }

    function Start-SgNextBench {
        # Sequentially processes the queued one-off runs (the quick benchmark
        # is the only user of this queue since v0.3.0): one engine run per item.
        if ($script:GenState.IsRunning) { return }
        if ($script:GenState.CancelRequested) {
            if($script:BenchQueue.Count -gt 0){ $log.AppendText("`r`nQueued runs cancelled.") }
            $script:BenchQueue.Clear(); $script:BenchTotal = 0; $script:BenchStartedAt = $null; return
        }
        if ($script:BenchQueue.Count -eq 0) {
            if ($script:BenchTotal -gt 0) {
                $queueElapsed = ''
                if ($script:BenchStartedAt) { $queueElapsed = ' | total elapsed ' + (Format-SgDuration ((Get-Date) - $script:BenchStartedAt).TotalSeconds) }
                $status.Text = "Benchmark finished - $script:BenchTotal run(s) processed$queueElapsed"
                $log.AppendText("`r`nBenchmark finished - $script:BenchTotal run(s) processed.")
                $script:BenchStartedAt = $null
                $script:BenchTotal = 0
            }
            return
        }
        $item = $script:BenchQueue[0]
        $script:BenchQueue.RemoveAt(0)
        if (-not $script:BenchStartedAt) { $script:BenchStartedAt = Get-Date }
        $benchPaths = @((Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)),
            (Get-AbsoluteAppPath ([string]$script:Settings.DiffusionModelPath)),
            (Get-AbsoluteAppPath ([string]$script:Settings.LlmPath)),
            (Get-AbsoluteAppPath ([string]$script:Settings.VaePath)),
            (Get-AbsoluteAppPath ([string]$script:Settings.TokenizerPath)))
        $missingBench = @($benchPaths | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
        if ($missingBench.Count -gt 0) {
            $log.AppendText("`r`nBenchmark stopped - required file(s) not found: $($missingBench -join ', ')")
            $script:BenchQueue.Clear(); $script:BenchTotal = 0
            $status.Text = 'Benchmark stopped - missing model files (click Model files to check the paths)'
            return
        }
        $gpuIdx=-1; if($script:Settings.Contains('PreferredGpuIndex')){ try { $gpuIdx=[int]$script:Settings.PreferredGpuIndex } catch { $gpuIdx=-1 } }
        $benchSteps = $(if($null -ne $item.Steps){[int]$item.Steps}else{[int]$script:Settings.Steps})
        $job=[pscustomobject]@{Engine=$benchPaths[0];Root=$script:AppRoot;Backend=[string]$script:Settings.Backend;Diffusion=$benchPaths[1];Llm=$benchPaths[2];Vae=$benchPaths[3];Tokenizer=$benchPaths[4];OutputPath=(Get-AbsoluteAppPath ([string]$script:Settings.OutputPath));Steps=$benchSteps;ChosenSteps=$benchSteps;Cfg=$(if($null -ne $item.Cfg){[double]$item.Cfg}else{[double]$script:Settings.CfgScale});Width=[int]$item.W;Height=[int]$item.H;Count=1;Seed=[long]$item.Seed;Prompt=[string]$item.Prompt;GpuIndex=$gpuIdx;SpeedMode='Exact';InitImage=$null;InitStrength=0.0;InitMask=$null;InitMaskMode=$null;Pass2Prompt=$null;InitMask2=$null;NegativePrompt=$item.NegativePrompt;SamplingMethod=$item.SamplingMethod;Scheduler=$item.Scheduler}
        # Benchmark runs (Tag 'bench') write into the benchmarks folder instead
        # of outputs, so test renders never pollute the file list.
        if ($item.PSObject.Properties['Tag'] -and [string]$item.Tag -eq 'bench') {
            $benchDir = Join-Path $script:AppRoot 'benchmarks'
            if (-not (Test-Path -LiteralPath $benchDir)) { New-Item -ItemType Directory -Path $benchDir -Force | Out-Null }
            $job = $job.PSObject.Copy(); $job.OutputPath = $benchDir
            $log.AppendText(("`r`nQuick benchmark run {0} of {1}: {2} x {3} at {4} engine steps..." -f ($script:BenchTotal - $script:BenchQueue.Count), $script:BenchTotal, $item.W, $item.H, $job.Steps))
            $status.Text = ("Benchmark run {0} of {1} at {2} x {3}..." -f ($script:BenchTotal - $script:BenchQueue.Count), $script:BenchTotal, $item.W, $item.H)
        }
        Start-SgGeneration -Job $job
    }

    # --- end Timer + Process worker ---

    $generate.Add_Click({
        # Prompts are sent to the engine as a single line; pasted multi-line text is
        # flattened so no characters are lost or misinterpreted in process arguments.
        $p=($prompt.Text -replace "(\r?\n)+",' ').Trim(); if(-not $p){[System.Windows.Forms.MessageBox]::Show('Enter an image prompt first.','Prompt required')|Out-Null;return}
        $enginePath=Get-AbsoluteAppPath ([string]$script:Settings.EnginePath)
        $paths=@($enginePath,(Get-AbsoluteAppPath $modelControls.DiffusionModelPath.Text),(Get-AbsoluteAppPath $modelControls.LlmPath.Text),(Get-AbsoluteAppPath $modelControls.VaePath.Text),(Get-AbsoluteAppPath $modelControls.TokenizerPath.Text))
        foreach($path in $paths){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){[System.Windows.Forms.MessageBox]::Show("Required file not found:`r`n$path`r`n`r`nCheck Hardware / Setup or the model file paths.",'Missing file',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error)|Out-Null;return}}
        $outPath=Get-AbsoluteAppPath $out.Text.Trim();if(-not $outPath){[System.Windows.Forms.MessageBox]::Show('Choose an output folder.','Output folder')|Out-Null;return};if(-not(Test-Path -LiteralPath $outPath)){New-Item -ItemType Directory -Path $outPath -Force|Out-Null}
        $wi=0;$he=0;if(-not [int]::TryParse($wBox.Text,[ref]$wi) -or -not [int]::TryParse($hBox.Text,[ref]$he) -or -not (Test-SgImageDimension $wi) -or -not (Test-SgImageDimension $he)){[System.Windows.Forms.MessageBox]::Show('Width and height must be between 64 and 8192 pixels and multiples of 16.','Invalid dimensions')|Out-Null;return}
        $st=0;$cf=0.0;$sd=0;if(-not [int]::TryParse($steps.Text,[ref]$st) -or $st -lt 1 -or $st -gt 200){[System.Windows.Forms.MessageBox]::Show('Steps must be between 1 and 200.','Invalid steps')|Out-Null;return};if(-not (ConvertTo-SgDouble $cfg.Text ([ref]$cf)) -or [double]::IsNaN($cf) -or [double]::IsInfinity($cf) -or $cf -le 0 -or $cf -gt 30){[System.Windows.Forms.MessageBox]::Show('CFG scale must be greater than 0 and no more than 30 (dot or comma both work, e.g. 3.5 or 3,5).','Invalid CFG')|Out-Null;return};if(-not [int]::TryParse($seed.Text,[ref]$sd) -or $sd -lt -1){[System.Windows.Forms.MessageBox]::Show('Seed must be -1 (random) or a non-negative integer.','Invalid seed')|Out-Null;return}
        # Image count: any whole number >= 1 - no artificial cap. Practical
        # limits (disk space, hours of runtime) are the user's choice, with a
        # plain-language warning for very large batches.
        $n=0; if(-not [int]::TryParse(([string]$count.Text).Trim(),[ref]$n) -or $n -lt 1){[System.Windows.Forms.MessageBox]::Show('Number of images must be a whole number of 1 or more.','Invalid image count')|Out-Null;return}
        if($n -gt 200){
            $hours=[Math]::Round($n*0.35/60,1)
            $bigAnswer=[System.Windows.Forms.MessageBox]::Show(("You are about to render {0} images in one batch. This can run for many hours (rough estimate: {1} h) and needs disk space for {0} images. Cancel stops it at any time, Pause freezes it and Resume continues later. Start now?" -f $n,$hours),'Large batch',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
            if($bigAnswer -ne [System.Windows.Forms.DialogResult]::Yes){return}
        }
        # Keep the random base seed low enough that base+count stays inside the
        # engine's 32-bit seed range even for very large batches.
        $baseSeed=$sd;if($baseSeed -eq -1){$baseSeed=Get-Random -Minimum 1 -Maximum ([Math]::Max(2, 2147483000 - [Math]::Min($n, 2000000000)))}
        if(($wi -ge 2560 -or $he -ge 2560) -and [System.Windows.Forms.MessageBox]::Show("You are about to render at $wi x $he directly. Large renders can use substantial VRAM and RAM and may take a long time. Continue?",'Large image warning',[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning) -ne 'Yes'){return}
        $script:Settings.ImageStyle=[string]$style.SelectedItem;$script:Settings.EnginePath=Get-RelativeAppPath $enginePath;$script:Settings.DiffusionModelPath=Get-RelativeAppPath $paths[1];$script:Settings.LlmPath=Get-RelativeAppPath $paths[2];$script:Settings.VaePath=Get-RelativeAppPath $paths[3];$script:Settings.TokenizerPath=Get-RelativeAppPath $paths[4];$script:Settings.OutputPath=Get-RelativeAppPath $outPath;$script:Settings.Steps=$st;$script:Settings.CfgScale=$cf;$script:Settings.Width=$wi;$script:Settings.Height=$he;$script:Settings.ImageCount=$n;$script:Settings.Seed=$sd
        # v0.3.45 (fix): the write must go through $script:Settings - a local
        # $history write inside this handler dies with the handler's scope,
        # which resurrected a stale prompt snapshot on the next save.
        # v0.3.52 (user: 'i wrote Line 1, enter, Line 2 ... and the prompt comes
        # back as one line'): the ENGINE needs one line, but the history must
        # keep the prompt AS TYPED (with its line breaks) - the flattened $p is
        # only for the process arguments and the image info panel. The Recent
        # list now restores the original multi-line prompt.
        if (-not $script:HistoryLocked) { $histEntry=[string]$prompt.Text.Trim(); $newHist=@($histEntry)+@($script:Settings.PromptHistory|Where-Object{$_ -ne $histEntry});$script:Settings.PromptHistory=@($newHist|Select-Object -First 20) } else {
            # v0.3.52 (user report 'sometimes the prompt is not saved correctly'):
            # the code was set but NOT entered this session (locked) - the
            # privacy rule refuses plaintext, so the prompt goes NOWHERE (no
            # history, no sidecar). That used to be completely silent; the
            # image-info panel then said '(not saved...)'. Say it out loud:
            # status + log every time, and a one-time popup per session so the
            # user learns WHY the info panel is empty on those images.
            $status.Text='History code not entered - the prompt is NOT saved this session (the History button unlocks it)'
            try { $log.AppendText(("`r`nNote: the history code was not entered, so this prompt is not stored (not in the history, not in the image info). Enter the code via the History button (second row, next to ''Active options...'') > 'Type the code (unlock the saved prompts)...' to save prompts again.")) } catch {}
            if (-not $script:SgLockedPromptHintShown) {
                $script:SgLockedPromptHintShown=$true
                try { [System.Windows.Forms.MessageBox]::Show("Your history code was not entered, so prompts are not saved this session.`r`n`r`nImages render normally, but the prompt history and the image-info panel stay empty for them.`r`n`r`nTo save prompts again: the History button (second row, next to 'Active options...') > 'Type the code (unlock the saved prompts)...'",'Prompt history is locked - prompts are not saved',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null } catch {}
            }
            $script:Settings.PromptHistory=@()
        }
        # v0.3.52 (audit fix B): Save-Settings never returns $false - it THROWS
        # on a write failure, so the old 'if(-not (Save-Settings))' guard was
        # dead code and a real failure (disk full, read-only folder) crashed
        # out of the click handler as an unhandled exception. Catch it here
        # and say what actually happened.
        try { [void](Save-Settings) } catch {
            [System.Windows.Forms.MessageBox]::Show(("Settings could not be saved - generation was not started.`r`n`r`n"+$_.Exception.Message+"`r`n`r`nCheck free disk space and that the Sootglass folder is writable."),'Settings save failed',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null
            try { [void](Write-SgErrorLog 'Settings save failed in Generate' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+$($_.Exception.Message))) } catch {}
            return
        }
        if (-not $script:HistoryLocked) { if($historyPick.Items.Count -eq 0 -or [string]$historyPick.Items[0] -ne $p){$historyPick.Items.Insert(0,$p)};while($historyPick.Items.Count -gt 10){$historyPick.Items.RemoveAt($historyPick.Items.Count-1)} }
        # 'None (no style)' falls through to default{''}: the prompt is sent
        # exactly as typed, with nothing prepended.
        $stylePrefix=switch([string]$style.SelectedItem){'Photorealistic'{'photorealistic, lifelike, realistic textures, natural lighting'}'Anime'{'anime style, expressive line art, cel shading'}'Digital illustration'{'polished digital illustration'}'Oil painting'{'oil painting, rich brush strokes'}'Watercolor'{'watercolor painting, soft pigment texture'}'3D render'{'high quality 3D render, detailed materials'}'Comic book'{'comic book art, inked outlines, bold colors'}'Cinematic'{'cinematic composition, dramatic lighting'}'Fantasy art'{'epic fantasy art, dramatic lighting, highly detailed'}'Dark fantasy / gothic'{'dark fantasy, gothic atmosphere, moody dramatic shadows'}'Cyberpunk / sci-fi'{'cyberpunk, neon lights, futuristic, rain-slick streets'}'Studio portrait'{'professional studio portrait, softbox lighting, clean background'}'Sketch / pencil drawing'{'detailed pencil sketch, graphite shading, white background'}'Pixel art'{'pixel art, 16-bit retro game style, crisp pixels'}'Synthwave / retro 80s'{'retro 80s synthwave, neon grid, sunset glow'}'Low poly 3D'{'low poly 3d render, flat shaded, minimalist'}default{''}}
        # Do not double the style prefix: a prompt picked from the history
        # dropdown already carries it (user saw 'photorealistic, lifelike...'
        # twice in the engine command line).
        $isLayoutPrompt=Test-SgLayoutPrompt $p
        # v0.3.46: LAYOUT - read the armed layout BEFORE the steering prefix
        # is composed (it used to be read further down, so at steering time
        # $initImage was still null and the steering text never reached the
        # prompt - the engine got the init image but an unguided prompt).
        $initImage=$null; $initStrength=0.45; $initMask=$null; $initMaskMode=$null
        $referenceImage=$null
        if($script:SgLayoutInit -and $script:SgLayoutInit.Path){
            $layoutAbs=Get-AbsoluteAppPath ([string]$script:SgLayoutInit.Path)
            $layoutMode=[string]$script:SgLayoutInit.MaskMode
            if(Test-Path -LiteralPath $layoutAbs -PathType Leaf){
                if($layoutMode -eq 'reference'){
                    # v0.3.48 REFERENCE EDIT: -r, not -i. No strength, no
                    # mask, no pixel-exact restore: the engine uses the
                    # reference latents and the prompt describes the change.
                    # --llm_vision is deliberately not required (CLI-verified);
                    # the engine's text-only conditioning note is informational.
                    $referenceImage=$layoutAbs
                    try { $log.AppendText("`r`nReference edit: passing the composed picture with -r; the prompt describes the change. No init strength or mask is used.") } catch {}
                } else {
                    $initImage=$layoutAbs; $initStrength=0.45
                    try { $initStrength=[double]$script:SgLayoutInit.Strength } catch {}
                    if($initStrength -lt 0.05){ $initStrength=0.05 }; if($initStrength -gt 0.95){ $initStrength=0.95 }
                    # v0.3.46 INPAINT: a saved mask (white = repaint, black =
                    # keep) turns the layout into a true inpaint job. MaskMode:
                    # 'subject' = repaint the subject box (change the subject),
                    # 'background' = repaint everything outside the subject box.
                    # Older armed layouts without a mode used background-keep.
                    $maskRel=[string]$script:SgLayoutInit.Mask
                    $initMaskMode='background'
                    if($script:SgLayoutInit.MaskMode){ $initMaskMode=[string]$script:SgLayoutInit.MaskMode }
                    if($maskRel){
                        $maskAbs=Get-AbsoluteAppPath $maskRel
                        if(Test-Path -LiteralPath $maskAbs -PathType Leaf){ $initMask=$maskAbs }
                        elseif($initMaskMode -ne 'all'){ $initMaskMode=$null }
                    } elseif($initMaskMode -ne 'all' -and $initMaskMode -ne 'direct'){ $initMaskMode=$null }
                }
            } else {
                # Qwen audit finding 11: say so - a missing layout file used
                # to degrade the run to plain txt2img with no message.
                try { $log.AppendText("`r`nLayout: the armed init or reference image file is missing - the batch runs as a plain text-to-image.") } catch {}
                $script:SgLayoutInit=$null; Update-SgLayoutLabel
            }
        }
        # v0.3.50 (user: prompt 'impress me' produced a cat-dog chimera and
        # melted arms): a very short prompt leaves the model to improvise,
        # which is exactly where the mush lives - subject fusion and anatomy
        # soup. A typed prompt shorter than 15 characters gets a small
        # quality block appended, so even a lazy prompt inherits composition
        # and detail guidance on top of the selected style. Layout prompts
        # (their own steering) are exempt, and the history still records the
        # prompt exactly as typed.
        $sgShortBoost='highly detailed, sharp focus, strong composition, professional quality'
        $sgShortPrompt=($p.Length -lt 15)
        $generationPrompt=if($isLayoutPrompt){$p}elseif($stylePrefix -and -not $p.ToLowerInvariant().StartsWith($stylePrefix.ToLowerInvariant())){"$stylePrefix, $p$(if($sgShortPrompt){', '+$sgShortBoost})"}elseif($sgShortPrompt){"$p, $sgShortBoost"}else{$p}
        $basePrompt=$generationPrompt
        $pass2Prompt=$null; $initMask2=$null
        # v0.3.46: LAYOUT steering - with an init image active, tell the
        # model (up front, where it carries the most weight) what the layout
        # means: keep the composition and positions, repaint the details.
        if($initImage){
            # v0.3.46 FULL-SCENE 2-PASS: MaskMode 'all' with BOTH masks (the
            # editor saves mask.png = subject box white + mask2.png = subject
            # box black) runs the SAME image twice: pass 1 repaints the
            # subject box (strength 1.0), pass 2 repaints everything around
            # it from the pass-1 result (strength 1.0). CLI-verified chain:
            # dragon became an eagle INSIDE one continuous beach scene.
            if($initMask -and $initMaskMode -eq 'all'){
                $m2Abs=Get-AbsoluteAppPath ([string]$script:SgLayoutInit.Mask2)
                if(Test-Path -LiteralPath $m2Abs -PathType Leaf){
                    $initMask2=$m2Abs
                    $steer='replace the subject in the reference image with what the prompt describes; paint it inside the scene described in the prompt, matching perspective, scale and lighting'
                    $steerBg='keep the subject area of the reference image exactly unchanged; completely repaint everything outside the subject with the environment and scene described in the prompt, matching the subject lighting, perspective and scale so the whole frame becomes one continuous scene'
                    $pass2Prompt="$steerBg, $basePrompt"
                    $generationPrompt="$steer, $basePrompt"
                } else {
                    # DeepSeek audit finding 11: mask2.png gone (deleted,
                    # moved) - a single 'all' pass with the subject mask would
                    # be contradictory (scene-fill steering + a mask that pins
                    # everything outside the box). Downgrade to a subject
                    # change so the steering matches what the mask enforces.
                    $initMaskMode='subject'; $script:SgLayoutInit.MaskMode='subject'
                    $log.AppendText("`r`nLayout: background mask missing - running a single subject-change pass instead of the two-pass full scene.")
                }
            }
            if(-not $pass2Prompt){
            if($initMask){
                # v0.3.46 INPAINT steering: the mask enforces the composition
                # mechanically, so the prompt only has to describe WHAT to
                # paint in the white area of the mask.
                if($initMaskMode -eq 'painted'){
                    # v0.3.46 paint (hair recolor etc.): the painted strokes
                    # mark the exact edit region, so the prompt only has to
                    # describe the change. Same rule as always: NEVER say
                    # 'mask'/'marked' - the model cannot see the mask image
                    # and literalizes such wording as drawn outlines.
                    $steer='make the change described in the prompt to the relevant part of the reference image; keep everything else in the reference image exactly unchanged, including the face and identity; match the lighting, perspective and scale of the kept surroundings'
                } elseif($initMaskMode -eq 'subject'){
                    # NEVER say 'marked rectangle'/'mask' in steering: the model
                    # cannot see the mask image and literalizes the wording -
                    # live case: it PAINTED a red outline around the rectangle
                    # because the prompt said 'marked rectangle'. It only sees
                    # the init image (subject on background), so refer to that.
                    $steer='replace the subject in the reference image with what the prompt describes; keep everything else in the reference image exactly unchanged; match the lighting, perspective and scale of the kept surroundings'
                } else {
                    $steer='keep the subject area of the reference image exactly unchanged; completely repaint everything outside the subject with the scene described in the prompt, matching the subject lighting, perspective and scale so the whole frame becomes one continuous scene'
                }
            } elseif($initMaskMode -eq 'all'){
                # v0.3.46 FULL-SCENE mode (no mask): the layout only guides the
                # composition - the engine may repaint EVERYTHING: fill flat
                # color with the scene AND replace the subject as prompted.
                $steer='the flat solid-color areas of the reference layout are empty canvas: fill them completely with the environment and scene described in the prompt; replace the subject as the prompt describes; keep the composition, subject placement and camera framing of the layout, matching lighting, perspective and scale so the whole frame becomes one continuous scene'
            } else {
            # v0.3.46: a FLAT-COLOR background is 'empty canvas' - instruct the
            # model to fill the surroundings with the scene from the prompt.
            # An imported background image is real scene content to keep.
            $steer='follow the exact composition, subject placement and camera framing of the reference layout image; keep every subject in its position; repaint and refine all details with coherent lighting and realistic textures'
            try {
                if($script:SgLayoutInit -and $script:SgLayoutInit.SolidBg -and $initMaskMode -ne 'direct'){
                    $steer=$steer+'; the flat solid-color areas around the subject are empty canvas: fill them completely with the environment and scene described in the prompt, matching the subject scale, perspective and lighting so the whole frame becomes one continuous scene'
                }
            } catch {}
            }
            $generationPrompt="$steer, $generationPrompt"
            }
        }
        # v0.3.53: shared gate helper (same source as the main window).
        $sgBlockReason = Get-SgPromptBlockReason ([string]$generationPrompt)
        if ($sgBlockReason -eq 'MINOR_SAFETY') {
            [System.Windows.Forms.MessageBox]::Show("This prompt may sexualize a minor, so it was blocked. If the subject is an adult teen, explicitly state 18+.",'Minor-safety check',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null;return
        }
        if ($sgBlockReason -eq 'CONTENT_FILTER') {
            [System.Windows.Forms.MessageBox]::Show("The optional content filter is enabled and matched this prompt. Disable it in Generation settings to allow general adult content.",'Optional content filter',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null;return
        }
        $gpuIndex=-1; if($script:Settings.Contains('PreferredGpuIndex')){ try { $gpuIndex=[int]$script:Settings.PreferredGpuIndex } catch { $gpuIndex=-1 } }
        $speedMode=switch([string]$speedCombo.SelectedItem){'~2x faster (70%)'{'2x'}'~4x faster (50%)'{'4x'}default{'Exact'}}
        $negPrompt=[string]$script:Settings.NegativePrompt
        $samplingMethod=$null; if([string]$script:Settings.SamplingMethod -and [string]$script:Settings.SamplingMethod -ne 'Default (model)'){ $samplingMethod=[string]$script:Settings.SamplingMethod }
        $scheduler=$null; if([string]$script:Settings.Scheduler -and [string]$script:Settings.Scheduler -ne 'Default (model)'){ $scheduler=[string]$script:Settings.Scheduler }
        $job=[pscustomobject]@{Engine=$enginePath;Root=$script:AppRoot;Backend=[string]$script:Settings.Backend;Diffusion=$paths[1];Llm=$paths[2];Vae=$paths[3];Tokenizer=$paths[4];OutputPath=$outPath;Steps=$st;Cfg=$cf;Width=$wi;Height=$he;Count=$n;Seed=$baseSeed;Prompt=$generationPrompt;GpuIndex=$gpuIndex;SpeedMode=$speedMode;InitImage=$initImage;InitStrength=$initStrength;InitMask=$initMask;InitMaskMode=$initMaskMode;ReferenceImage=$referenceImage;Pass2Prompt=$pass2Prompt;InitMask2=$initMask2;NegativePrompt=$negPrompt;SamplingMethod=$samplingMethod;Scheduler=$scheduler}
        $generate.Enabled=$false;$cancel.Enabled=$true;$btnPause.Enabled=$true;$btnPause.Text='&Pause';$btnSkip.Enabled=$true;$log.Clear();$status.Text='Starting engine...';Start-SgGeneration -Job $job
    })
    $cancel.Add_Click({
        if ($script:GenState.IsRunning) {
            $script:GenState.CancelRequested = $true
            $cancel.Enabled = $false
            $generate.Enabled = $false
            $btnPause.Enabled = $false
            $btnSkip.Enabled = $false
            $status.Text = 'Cancelling generation...'
            $log.AppendText("`r`nCancellation requested. Stopping the engine and any child processes...")
            $f.Refresh()
            Stop-SgGen
            $generate.Enabled = $true
            $cancel.Enabled = $false
            $elapsedText = if ($script:GenState.JobStartedAt) { Format-SgDuration ((Get-Date) - $script:GenState.JobStartedAt).TotalSeconds } else { '0:00' }
            $prog.Visible = $false
            Restore-SgGeneratedPreview
            $status.Text = "Generation cancelled | total elapsed $elapsedText"
            $log.AppendText("`r`nGeneration cancelled. No further images will be started.")
        }
    })
    $openOut.Add_Click({$folder=Get-AbsoluteAppPath $out.Text;if(Test-Path -LiteralPath $folder){Start-Process explorer.exe -ArgumentList (Quote-ProcessArgument $folder)}})
    $f.Add_FormClosing({
        if($script:SgSelfUpdateBusy){ $_.Cancel=$true; [System.Windows.Forms.MessageBox]::Show('A Sootglass update is downloading. Cancel it in the update window first (or wait for it to finish).','Update in progress',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null; return }
        if($script:GenState.IsRunning){$script:GenState.CancelRequested=$true;Stop-SgGen}; if($f.Tag -ne 'RESETSETTINGS'){try { Save-SgWindowBounds $f } catch {}}
        # v0.3.53 leak sweep: dispose the startup timers with the window.
        foreach($sgT in @($script:GpuPollTimer,$script:StartupDialogTimer)){ if($sgT){ try { $sgT.Stop(); $sgT.Dispose() } catch {} } }})
    # v0.2.3: the window was already shown (frame + panels) before the
    # controls were added, so the Shown event has long passed by now: the
    # startup work is started explicitly instead of from the Shown event.
    $script:StartWindowWork={
        Hide-SgConsoleWindow
        # v0.3.8: make sure the optional LoRA folder exists (empty, never
        # auto-filled) so the Generation dialog has somewhere to point.
        try { [void](Ensure-SgLoraDir) } catch {}
        # v0.2.4: the adapter scan runs on a BACKGROUND runspace - the UI
        # thread stays free while it works.
        try { Start-SgGpuScan } catch {}
        $script:GpuPollTimer=New-Object System.Windows.Forms.Timer
        $script:GpuPollTimer.Interval=120
        # The tick is a PLAIN scriptblock on purpose: $script: inside a
        # GetNewClosure can point at the closure's own module scope, which
        # made the refresh a no-op in an earlier attempt.
        $script:GpuPollTimer.Add_Tick({
            try {
                $null = & $script:RefreshGpuSubtitle
                if ([bool]$script:GpuScanDone) { try { $script:GpuPollTimer.Stop() } catch {} }
            } catch { try { [void](Write-SgErrorLog 'GPU poll tick failed' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"
"+$_.Exception.Message)) } catch {} }
        })
        $script:GpuPollTimer.Start()
        # The history prompt and the startup download offer are opened from a
        # short one-shot timer, NOT directly: a modal opened while the main
        # window is still in its first activation sequence gets buried once
        # the owner finishes activating. 40 ms later the window is fully
        # activated, so the owned modal sits on a stable foreground owner.
        # The timer lives on $script: because plain scriptblocks do NOT capture
        # enclosing locals: the handler's scope is gone by tick time and a
        # function-local timer was $null inside the tick (live-reproduced:
        # Stop() threw 'method on a null-valued expression' and nothing
        # after it ran).
        $script:StartupDialogTimer=New-Object System.Windows.Forms.Timer
        # The history prompt and the startup download offer are opened from a
        # short one-shot timer, NOT directly inside Shown: a modal opened
        # while the main window is still in its first activation sequence
        # gets buried once the owner finishes activating (the prompt was not
        # staying on top after opening Sootglass). 200 ms later the window is
        # fully activated, so the owned modal sits on a stable foreground
        # owner - on top of Sootglass and focused, without pinning above other apps.
        # The timer lives on $script: because plain scriptblocks do NOT capture
        # enclosing locals: the Shown handler's scope is gone by tick time and
        # a function-local timer was $null inside the tick (live-reproduced:
        # Stop() threw 'method on a null-valued expression' every 200 ms and
        # nothing after it ran).
        $script:StartupDialogTimer=New-Object System.Windows.Forms.Timer
        # v0.2.3: 200 ms -> 40 ms. The pause only existed so the owned dialog
        # would land on a stable foreground owner; the window is activated
        # explicitly right before the dialog is shown, so the long wait is not
        # needed any more.
        $script:StartupDialogTimer.Interval=40
        $script:StartupDialogTimer.Add_Tick({
            try {
                $script:StartupDialogTimer.Stop()
                                try { $f.Activate() } catch {}
                Unlock-SgHistoryAfterShow
                Test-SgOfferStartupDownload $f
                try { & $script:RefreshGpuSubtitle } catch {
                    # v0.2.3: log instead of silently ignoring - the header then
                    # stays on 'GPU: detecting...' and the cause is invisible.
                    try { [void](Write-SgErrorLog 'GPU subtitle refresh failed' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"`r`n"+$_.Exception.GetType().FullName+': '+$_.Exception.Message+"`r`n"+$_.ScriptStackTrace)) } catch {}
                }
            } catch {
                # A failure here must never crash Sootglass with the WinForms error
                # dialog - it is logged instead and startup continues.
                try { [void](Write-SgErrorLog 'Startup dialog error' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"`r`n"+$_.Exception.GetType().FullName+': '+$_.Exception.Message+"`r`n"+$_.ScriptStackTrace)) } catch {}
            }
        })
        $script:StartupDialogTimer.Start()
    }
    # v0.2.4: one layout pass for the whole window instead of one per added
    # control (the layout was suspended while the UI was built).
    try { $f.ResumeLayout($true) } catch {}
    try { $left.ResumeLayout($true) } catch {}
    try { $right.ResumeLayout($true) } catch {}
    # v0.3.45 (fix): global UI-exception logging. Any unhandled exception from a
    # WinForms event handler (button click, timer tick, ...) used to show
    # only the runtime error dialog - with nothing in logs\ to diagnose
    # later. It is now logged with the full script stack, so a crash report
    # from the user pinpoints the exact handler and line.
    try {
        [System.Windows.Forms.Application]::add_ThreadException({
            param($exSender,$exArgs)
            try {
                $uiX=$exArgs.Exception
                # RuntimeExceptions carry an ErrorRecord with the exact
                # script position - ScriptStackTrace alone is often EMPTY for
                # them (live-verified on the 'Cannot index into a null array'
                # crash), so always log the ErrorRecord too.
                $uiErr=$null
                try { $uiErr=$uiX.ErrorRecord } catch {}
                $uiPos=''
                $uiErrStack=''
                if($uiErr){
                    try { $uiPos=$uiErr.InvocationInfo.PositionMessage } catch {}
                    try { $uiErrStack=$uiErr.ScriptStackTrace } catch {}
                }
                [void](Write-SgErrorLog 'UI thread exception (unhandled event handler)' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+
                    "`r`n"+$uiX.GetType().FullName+': '+$uiX.Message+
                    "`r`n`r`n--- Script position (ErrorRecord) ---`r`n"+$uiPos+
                    "`r`n`r`n--- PowerShell script stack ---`r`n"+$uiErrStack+"`r`n"+$uiX.ScriptStackTrace+
                    "`r`n`r`n--- .NET stack ---`r`n"+$uiX.StackTrace))
            } catch {}
        })
        [System.AppDomain]::CurrentDomain.add_UnhandledException({
            param($exSender,$exArgs)
            try {
                $unX=$exArgs.ExceptionObject -as [Exception]
                $unMsg=if($unX){$unX.GetType().FullName+': '+$unX.Message}else{[string]$exArgs.ExceptionObject}
                $unStack=if($unX){$unX.StackTrace}else{''}
                [void](Write-SgErrorLog 'Unhandled exception (CLR)' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+
                    "`r`n"+$unMsg+"`r`n`r`n--- .NET stack ---`r`n"+$unStack))
            } catch {}
        })
    } catch {}
    # v0.2.3: run the window's message loop instead of ShowDialog - the form
    # is already visible from the early Show() above.
    try { Update-SgLeftActionLayout ([Math]::Max(-999,([int]$prompt.Height - 96))) } catch {}
    Update-SgWorkspaceLayout
    try { Set-SgWindowTexture } catch {}
    # v0.2.3: start the startup dialogs (history prompt / download offer) and
    # the post-paint GPU name refresh. This must run BEFORE the message loop:
    # the winforms timer that drives it only ticks while the loop runs.
    try { & $script:StartWindowWork } catch { try { [void](Write-SgErrorLog 'Startup work failed' ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+"`r`n"+$_.Exception.GetType().FullName+': '+$_.Exception.Message+"`r`n"+$_.ScriptStackTrace)) } catch {} }
    [System.Windows.Forms.Application]::Run($f)
    if($preview.Image){$preview.Image.Dispose()}
    if($f.Tag -eq 'SETUP'){
        # v0.3.46 NIT fix: release the single-instance mutex BEFORE the setup
        # relaunch - the fresh process takes the mutex while this one is still
        # exiting, which used to race (the new instance could see the old one
        # as 'already running' and exit).
        # v0.3.52 (audit HIGH): the comment above claimed the release, but this
        # branch never actually released it (only the rescan branch did) - the
        # relaunched copy could die with 'already running'. Now really released.
        try { [void]$script:InstanceMutex.ReleaseMutex() } catch {}
        try { $script:InstanceMutex.Dispose() } catch {}
        $psExe=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        # v0.3.50: same treatment as the rescan relaunch - the fresh copy runs
        # DIRECTLY (-SgHiddenConsole skips the second self-relaunch) with a
        # born-minimized console, parked 1x1 by Hide-SgConsoleWindow. No black
        # PowerShell window behind the setup dialog.
        if(Test-Path -LiteralPath $psExe){Start-Process -FilePath $psExe -ArgumentList @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',(Quote-ProcessArgument $PSCommandPath),'-SetupOnly','-ReturnToGenerator','-SgHiddenConsole') -WindowStyle Minimized}
    }
}

# Show setup on first run or when explicitly requested. Otherwise open the generator directly.
# Hide the launcher console before ANY window appears (password prompt included).
try { Hide-SgConsoleWindow } catch {}
try {
    if ($SetupOnly -or -not [bool]$script:Settings.HardwareSetupComplete) {
        Show-SgSetupDialog
        # v0.3.50: 'Rescan hardware' restarts the app straight back into this
        # dialog (a fresh process does the fresh scan). Release the mutex
        # BEFORE the relaunch - the same race the SETUP round-trip fixed.
        if ($script:SgSetupRescanRequested) {
            $psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
            try { [void]$script:InstanceMutex.ReleaseMutex() } catch {}
            try { $script:InstanceMutex.Dispose() } catch {}
            # -ReturnToGenerator so the flow continues to the generator after
            # the rescan dialog is saved (first-run does the same on Save).
            # -SgHiddenConsole + Minimized: the fresh copy runs DIRECTLY (no
            # second self-relaunch) and its console is born minimized, then
            # parked 1x1 by Hide-SgConsoleWindow - no black window behind the
            # setup dialog. The dialog still forces itself Normal + centered
            # in Shown, so the minimized launch state cannot hide it.
            if (Test-Path -LiteralPath $psExe) { Start-Process -FilePath $psExe -ArgumentList @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',(Quote-ProcessArgument $PSCommandPath),'-SetupOnly','-ReturnToGenerator','-SgHiddenConsole') -WindowStyle Minimized }
            exit 0
        }
    }
    if ((-not $SetupOnly -or $ReturnToGenerator) -and [bool]$script:Settings.HardwareSetupComplete) {
        # v0.3.46 fix (2026-11-27): NO second Load-Settings here. Settings
        # were already loaded at startup; re-loading discarded the in-memory
        # history state the setup dialog had just established and re-prompted
        # for the code right after the user set one in first-run setup.
        # The history code prompt is raised from the generator's Shown event so
        # it appears over the main window, not as a floating pre-dialog.
        Show-GeneratorWindow
    }
} catch {
    # A startup error must never disappear silently (the console may already be hidden).
    $errText = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`r`n$($_.Exception.GetType().FullName): $($_.Exception.Message)`r`n$($_.ScriptStackTrace)"
    try { [void](Write-SgErrorLog 'Sootglass startup error' $errText) } catch {}
    try { [System.Windows.Forms.MessageBox]::Show(("Sootglass Studio could not start.`r`n`r`n"+$_.Exception.Message+"`r`n`r`nA technical report was saved to the logs folder."),'Sootglass Studio',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null } catch {}
    exit 1
}
