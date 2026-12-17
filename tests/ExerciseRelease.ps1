# Windows PowerShell 5.1. Run with an idle Capin instance and no pre-existing pins.
param([switch]$RegionAlt)
$ErrorActionPreference='Stop'
$scriptText=Get-Content (Join-Path $PSScriptRoot 'ExplorerRegionSmoke.ps1') -Encoding UTF8 -Raw
$qaRoot=$PSScriptRoot
. ([scriptblock]::Create($scriptText.Substring($scriptText.IndexOf('Add-Type -AssemblyName'),$scriptText.IndexOf('function Test-ExplorerPoint')-$scriptText.IndexOf('Add-Type -AssemblyName')).Replace('$PSScriptRoot','$qaRoot')))
$app=Get-Process Capin
Import-CapinSmokeChecks
if ($RegionAlt) {
 function Send-CaptureHotkey([byte]$keyCode) {
    $modifier = if ($keyCode -eq 0x58) {18} else {16}
    foreach ($vk in 17,$modifier,$keyCode) { Key $vk }
    foreach ($vk in $keyCode,$modifier,17) { Key $vk -Up }
 }
}
if(Window-ById 'PinWindow'){throw 'Non-test pin open'}
Add-Type -Path "$env:USERPROFILE\.nuget\packages\zxing.net\0.16.11\lib\net48\zxing.dll"
$writer=New-Object ZXing.BarcodeWriter
$writer.Format=[ZXing.BarcodeFormat]::QR_CODE
$writer.Options.Width=220
$writer.Options.Height=220
$qr=$writer.Write("https://example.invalid/Capin")
$sheet=New-Object Drawing.Bitmap(600,740)
$g=[Drawing.Graphics]::FromImage($sheet)
$g.Clear([Drawing.Color]::White)
$g.DrawImageUnscaled($qr,40,40)
for($i=0;$i -lt 14;$i++){$g.DrawString("Capin row $i",[Drawing.SystemFonts]::CaptionFont,[Drawing.Brushes]::Black,60,270+30*$i)}
$g.Dispose()
$form=New-Object Windows.Forms.Form
$form.FormBorderStyle='None'
$form.StartPosition='Manual'
$form.SetBounds(210,310,600,520)
$form.TopMost=$true
$panel=New-Object Windows.Forms.PictureBox
$panel.Image=$sheet
$panel.SetBounds(0,0,600,740)
$form.Controls.Add($panel)
$form.Show()
try{
 $form.Activate()
 $form.Refresh()
 [Windows.Forms.Application]::DoEvents()
 Start-Sleep -Milliseconds 350
 $a=[Windows.Point]::new(228,328)
 $b=[Windows.Point]::new(698,778)
 if([ExplorerQa]::GetAncestor(($ae::FromPoint($a)).Current.NativeWindowHandle,2) -ne $form.Handle){throw 'Unexpected target'}
 Send-CaptureHotkey 0x58
 $null=Wait overlay {Get-TestOverlay $a}
 Key 0x72
 Key 0x72 -Up
 Start-Sleep -Milliseconds 180
 Drag-Between $a $b
 $bar=Wait scroll {Window-ById 'ScrollCapture'}
 $form.TopMost=$false
 $form.Refresh()
 [Windows.Forms.Application]::DoEvents()
 Start-Sleep -Milliseconds 600
 $panel.Top=-110
 $form.Refresh()
 [Windows.Forms.Application]::DoEvents()
 Start-Sleep -Milliseconds 1300
 $progress=(Find $bar $ae::AutomationIdProperty 'ScrollProgress').Current.Name
 "Progress $progress"
 Click-Ui (Find $bar $ae::AutomationIdProperty 'ScrollFinish')
 $pin=Wait pin { [Windows.Forms.Application]::DoEvents();Window-ById 'PinWindow'}
 $img=Find $pin $ae::AutomationIdProperty 'PinnedImage'
 $size=$img.Current.BoundingRectangle
 "Captured $size"
 if ($size.Width -ne 470 -or $size.Height -ne 560){throw 'Unexpected stitched dimensions'}
 Click-Ui $img -Right
 $read=Wait qritem { $desktop.FindFirst($scope,[Windows.Automation.AndCondition]::new([Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty,[int]$app.Id),[Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,'PinQr'))) }
 $read.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
 $dialog=Wait qr { [Windows.Forms.Application]::DoEvents(); $desktop.FindFirst($scope,[Windows.Automation.AndCondition]::new([Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty,[int]$app.Id),[Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,'QrWindow'))) }
 $null=Wait qrresult { (Find $dialog $ae::AutomationIdProperty 'QrContent').GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq 'https://example.invalid/Capin' }
 'PASS live EXE F3, scroll +110, pinned 470x560, QR result'
 Click-Ui (Find $dialog $ae::AutomationIdProperty 'QrClose')
 Start-Sleep -Milliseconds 350
 $win=$pin.Current.BoundingRectangle
 $edge=[Windows.Point]::new($win.Left+4,$win.Top+150)
 $screen=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
 $edgeY=$screen.Bottom-460
 $controlled=[Windows.Point]::new($screen.Left+11,$edgeY)
 if(($ae::FromPoint($edge)).Current.ProcessId -ne $app.Id){throw 'Test pin not under pointer'}
 Key 17
 try{Drag-Between $edge $controlled}finally{Key 17 -Up}
 Start-Sleep -Milliseconds 350
 $win=$pin.Current.BoundingRectangle
 "Ctrl left=$($win.Left)"
 if($win.Left -le $screen.Left -or $win.Left -gt ($screen.Left+14)){throw 'Ctrl bypass'}
 Drag-Between ([Windows.Point]::new($win.Left+4,$win.Top+150)) ([Windows.Point]::new($screen.Left+10,$edgeY-100))
 Start-Sleep -Milliseconds 350
 if($pin.Current.BoundingRectangle.Left -ne $screen.Left){throw 'Edge snap'}
 'PASS physical drag, Ctrl bypass and screen edge snap'
 Close-TestPin $pin
 Start-Sleep -Milliseconds 400
 $form.TopMost=$true
 $form.Refresh()
 [Windows.Forms.Application]::DoEvents()
 $expected=New-TestScreenBitmap ([Windows.Rect]::new(228,328,470,450))
 Send-CaptureHotkey 0x58
 $null=Wait overlay {Get-TestOverlay $a}
 1..15|ForEach-Object { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 35 }
 "Focused $($ae::FocusedElement.Current.ProcessId) app=$($app.Id)"
 $hint=Find (Get-TestOverlay $a) $ae::AutomationIdProperty 'DesktopCaptureHint'
 "Hint $($hint.Current.Name)"
 Key 0x52
 Start-Sleep -Milliseconds 65
 Key 0x52 -Up
 $repeat=Wait repeat { [Windows.Forms.Application]::DoEvents();Window-ById 'PinWindow'}
 Start-Sleep -Milliseconds 350
 if(!(Compare-ExplorerPin $repeat $expected)){throw 'Repeat mismatch'}
 $expected.Dispose()
 'PASS R fresh repeated pixels'
 Close-TestPin $repeat
 Start-Sleep -Milliseconds 300
 Send-CaptureHotkey 0x58
 $null=Wait overlay {Get-TestOverlay $a}
 Key 0x72
 Key 0x72 -Up
 Drag-Between $a $b
 $null=Wait scroll { $dialog=Window-ById 'ScrollCapture'; if($dialog){(Find $dialog $ae::AutomationIdProperty 'ScrollProgress').Current.Name} }
 Key 27
 Key 27 -Up
 $null=Wait cancelled { [Windows.Forms.Application]::DoEvents(); !(Window-ById 'ScrollCapture') }
 if((Window-ById 'ScrollCapture') -or (Window-ById 'PinWindow')){throw 'Scroll Esc'}
 'PASS long screenshot Escape'
 Start-Sleep -Milliseconds 350
 $front=New-Object Windows.Forms.Form
 try{
    $front.FormBorderStyle='None'
    $front.StartPosition='Manual'
    $front.SetBounds(335,430,294,178)
    $front.BackColor=[Drawing.Color]::RoyalBlue
    $front.TopMost=$true
    $front.Show()
    $front.Refresh()
    [Windows.Forms.Application]::DoEvents()
    $point=[Windows.Point]::new(415,510)
    Point-At $point
    Start-Sleep -Milliseconds 200
    if([ExplorerQa]::GetAncestor(($ae::FromPoint($point)).Current.NativeWindowHandle,2) -ne $front.Handle){throw 'Overlapping target not in front'}
    Send-CaptureHotkey 0x57
    $pin=Wait overlap { [Windows.Forms.Application]::DoEvents();Window-ById 'PinWindow' }
    $area=(Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
    if ($area.Width -ne 294 -or $area.Height -ne 178){throw "Overlap wrong: $area"}
    'PASS top of overlapping windows pinned at 294x178'
 }finally{$front.Close()}
}finally{
 if(Window-ById 'ScrollCapture'){Click-Ui (Find (Window-ById 'ScrollCapture') $ae::AutomationIdProperty 'ScrollCancel')}
 if(Window-ById 'DesktopCaptureWindow'){Cancel-Capture}
 $form.Close()
 $sheet.Dispose()
 $qr.Dispose()
 if(Window-ById 'PinWindow'){Close-TestPin (Window-ById 'PinWindow')}
}
