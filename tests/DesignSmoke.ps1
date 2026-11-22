# Invoked by DesktopSmoke.ps1 -Design after the workbench is visible.
function Get-Dialog($title) {
    $handle = [IntPtr]$main.Current.NativeWindowHandle
    $popup = [DodoTestInput]::GetLastActivePopup($handle)
    if ($popup -eq [IntPtr]::Zero -or $popup -eq $handle) { return }
    try {
        $window = $element::FromHandle($popup)
        if ($window.Current.ProcessId -eq $app.Id -and $window.Current.Name -eq $title) { return $window }
    } catch [Windows.Automation.ElementNotAvailableException] {}
}

function Test-Dialog($id, $title, $file) {
    Press-Button $main $id
    $dialog = Wait-For $title { Get-Dialog $title }
    Focus-Window $dialog
    Save-Evidence $dialog $file
    Send-Key 27 $dialog
    $null = Wait-For "$title closed" { !(Get-Dialog $title) }
    $null = Wait-For 'workbench interactive after dialog' { (By-Id $main $id).Current.IsEnabled }
    Write-Output "PASS UI03: $title opens and Esc returns to the workbench"
}

Focus-Window $main
Save-Evidence $main 'workbench.png'
$focusBefore = $element::FocusedElement
Send-Key 9
$null = Wait-For 'Tab moved keyboard focus inside workbench' {
    $focusAfter = $element::FocusedElement
    $focusAfter.Current.ProcessId -eq $app.Id -and
        $focusAfter.Current.IsKeyboardFocusable -and
        !$focusAfter.Equals($focusBefore)
}
$focused = $element::FocusedElement
Save-Evidence $main 'workbench-tab.png'
Write-Output "PASS UI04: Tab focus on $($focused.Current.Name) ($($focused.Current.AutomationId))"

Test-Dialog 'TranslationSettingsButton' '翻译设置' 'settings-translation.png'
Test-Dialog 'RecognitionSettings' '图片识别设置' 'settings-recognition.png'
Test-Dialog 'HotKeySettings' '全局快捷键' 'settings-hotkeys.png'

$bounds = $main.Current.BoundingRectangle
$dpi = [DodoTestInput]::GetDpiForWindow([IntPtr]$main.Current.NativeWindowHandle)
$width = [int][Math]::Round(590 * $dpi / 96)
if (![DodoTestInput]::SetWindowPos([IntPtr]$main.Current.NativeWindowHandle, [IntPtr]::Zero,
    0, 0, $width, [int]$bounds.Height, 0x16)) {
    throw 'Could not resize test workbench'
}
$null = Wait-For 'narrow viewport' { $main.Current.BoundingRectangle.Width -le $width + 8 }
foreach ($id in 'CaptureTranslate', 'CaptureDesktopButton', 'RecognitionSettings') {
    $null = Wait-For "$id at narrow width" {
        $control = By-Id $main $id
        $control -and !$control.Current.IsOffscreen
    }
}
Save-Evidence $main 'workbench-narrow.png'
Write-Output "PASS UI01: key commands visible at 590 DIP ($width physical pixels)"
