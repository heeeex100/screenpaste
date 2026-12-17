# Invoked by DesktopSmoke.ps1 -Design from the compact launcher.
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
    if (!$NoPhysicalInput) { Focus-Window $dialog }
    if ($id -eq 'RecognitionSettings') {
        if (!(By-Id $dialog 'VisionLocalLanguage')) { throw 'Local OCR language control is missing' }
        foreach ($visionId in 'VisionServiceUrl', 'VisionModel', 'VisionApiKey') {
            if (By-Id $dialog $visionId) { throw "Recognition dialog still exposes: $visionId" }
        }
        Write-Output 'PASS GL04: OCR settings expose the local language control; cloud fields are absent'
    }
    if ($id -eq 'HotKeySettings') {
        foreach ($command in 'CaptureTranslate', 'CaptureImage', 'PinRegion', 'PinWindow', 'PinClipboard') {
            $key = By-Id $dialog "Record${command}HotKeyButton"
            if (!$key) { throw "Missing hotkey recording control: $command" }
            $gesture = By-Id $dialog "${command}HotKeyGesture"
            $status = By-Id $dialog "${command}HotKeyStatus"
            if (!$gesture -or !$status) { throw "Missing gesture or status for $command" }
            Write-Output "HS01 $command = $($gesture.Current.Name), $($status.Current.Name)"
        }
        if (By-Id $dialog 'RecordTranslateClipboardHotKeyButton') { throw 'Removed shortcut is present in settings' }
        $notice = $dialog.FindAll($desc, [Windows.Automation.Condition]::TrueCondition) |
            Where-Object { $_.Current.Name -match '无法注册以下快捷键' } | Select-Object -First 1
        if ($notice) { Write-Output "GL01 hotkey registration notice: $($notice.Current.Name)" }
    }
    Save-Evidence $dialog $file
    if ($id -eq 'HotKeySettings' -and !$NoPhysicalInput) {
        $recordId = 'RecordPinRegionHotKeyButton'
        $gestureId = 'PinRegionHotKeyGesture'
        $statusId = 'PinRegionHotKeyStatus'
        $recordButton = By-Id $dialog $recordId
        $originalGesture = (By-Id $dialog $gestureId).Current.Name
        $originalStatus = (By-Id $dialog $statusId).Current.Name
        $recordButton.SetFocus()
        Send-Key 32 $dialog
        $null = Wait-For 'region shortcut recording' {
            (By-Id $dialog $statusId).Current.Name -match '录制中'
        }
        Save-Evidence $dialog 'settings-hotkeys-recording.png'
        Send-Key 27 $dialog
        $null = Wait-For 'recording cancelled with original binding and focus' {
            $current = Get-Dialog $title
            if (!$current) { throw 'Escape closed settings while recording' }
            (By-Id $current $recordId).Current.HasKeyboardFocus -and
                (By-Id $current $gestureId).Current.Name -eq $originalGesture -and
                (By-Id $current $statusId).Current.Name -eq $originalStatus
        }
        Write-Output 'PASS HS01: Escape cancels recording, retains the shortcut, and keeps focus on the same row'
    }
    if ($NoPhysicalInput) {
        $dialog.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    } else {
        Send-Key 27 $dialog
    }
    $null = Wait-For "$title closed" { !(Get-Dialog $title) }
    $null = Wait-For 'main window interactive after dialog' { (By-Id $main $id).Current.IsEnabled }
    $closeMethod = if ($NoPhysicalInput) { 'UI Automation Close' } else { 'Esc' }
    Write-Output "PASS UI03: $title opens and $closeMethod restores the main view"
}

if (!$NoPhysicalInput) { Focus-Window $main }
Save-Evidence $main 'launcher.png'
$launcherBounds = $main.Current.BoundingRectangle
$captureBounds = (By-Id $main 'CaptureDesktopButton').Current.BoundingRectangle
Write-Output "BI01 startup bounds (physical pixels): launcher=$launcherBounds; region command=$captureBounds"
foreach ($id in 'CaptureDesktopButton', 'CaptureText', 'OpenTranslationWorkbenchButton', 'HotKeySettings') {
    $control = By-Id $main $id
    if (!$control -or $control.Current.IsOffscreen -or !$control.Current.Name -or !$control.Current.IsKeyboardFocusable) {
        throw "Launcher control lacks a visible keyboard and automation entry: $id"
    }
}
$shortcut = $main.FindAll($desc, [Windows.Automation.Condition]::TrueCondition) |
    Where-Object { $_.Current.Name -match 'Ctrl\+Shift\+W' -and !$_.Current.IsOffscreen } |
    Select-Object -First 1
if ($shortcut) { Write-Output 'PASS GL01: window pin shortcut has a visible automation name' }
else { Write-Warning 'GL01: default Ctrl+Shift+W shortcut is unavailable through launcher UI Automation' }
Write-Output 'PASS GL01: visible launcher actions are named and keyboard-focusable'
Press-Button $main 'OpenTranslationWorkbenchButton'
$null = Wait-For 'workbench visible after opening from launcher' {
    $draft = By-Id $main 'WorkbenchSource'
    $draft -and !$draft.Current.IsOffscreen
}
Press-Button $main 'ReturnToPinHomeButton'
$null = Wait-For 'region command visible after returning from workbench' {
    $capture = By-Id $main 'CaptureDesktopButton'
    $capture -and !$capture.Current.IsOffscreen
}
Write-Output 'PASS PF05: workbench opens from the launcher and Return restores region capture'
Press-Button $main 'OpenTranslationWorkbenchButton'
if (!$NoPhysicalInput) { Focus-Window $main }
foreach ($id in 'WorkbenchSource', 'WorkbenchTranslation', 'SubmitSource', 'CopyWorkbenchResult') {
    $null = Wait-For "visible workbench command $id" {
        $control = By-Id $main $id
        $control -and !$control.Current.IsOffscreen
    }
}
function Set-WorkbenchSize([int]$widthDip, [int]$heightDip) {
    $handle = [IntPtr]$main.Current.NativeWindowHandle
    $dpi = [DodoTestInput]::GetDpiForWindow($handle)
    $width = [int][Math]::Round($widthDip * $dpi / 96)
    $height = [int][Math]::Round($heightDip * $dpi / 96)
    if (![DodoTestInput]::SetWindowPos($handle, [IntPtr]::Zero, 0, 0, $width, $height, 0x16)) {
        throw 'Could not resize test workbench'
    }
    $null = Wait-For 'requested workbench size' {
        $rect = $main.Current.BoundingRectangle
        [Math]::Abs($rect.Width - $width) -le 8 -and [Math]::Abs($rect.Height - $height) -le 8
    }
}

function Write-WorkbenchBounds($label) {
    Write-Output "$label window $($main.Current.BoundingRectangle)"
    foreach ($id in 'WorkbenchSource', 'WorkbenchTranslation', 'CopyWorkbenchSource', 'CopyWorkbenchResult', 'SubmitSource') {
        $control = By-Id $main $id
        if ($control) { Write-Output "$id $($control.Current.BoundingRectangle)" }
    }
}

function Get-WorkbenchScroll {
    foreach ($control in $main.FindAll($desc, [Windows.Automation.Condition]::TrueCondition)) {
        $pattern = $null
        if ($control.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern, [ref]$pattern) -and
            $pattern.Current.VerticallyScrollable) {
            return $pattern
        }
    }
    throw 'The narrow workbench has no vertical scrolling'
}

function Test-FixedWorkbenchActions([int]$widthDip, [int]$heightDip) {
    Set-WorkbenchSize $widthDip $heightDip
    $scroll = Get-WorkbenchScroll
    $scroll.SetScrollPercent(-1, 0)
    $buttonBefore = Wait-For "submit visible before scrolling at ${widthDip}×${heightDip} DIP" {
        $button = By-Id $main 'SubmitSource'
        if ($button -and !$button.Current.IsOffscreen -and $button.Current.IsEnabled -and
            $button.Current.BoundingRectangle.Bottom -le $main.Current.BoundingRectangle.Bottom) {
            $button.Current.BoundingRectangle
        }
    }
    Save-Evidence $main "workbench-${widthDip}x${heightDip}.png"
    $scroll.SetScrollPercent(-1, 100)
    $null = Wait-For "translation and fixed submit visible after scrolling at ${widthDip}×${heightDip} DIP" {
        $target = By-Id $main 'WorkbenchTranslation'
        $button = By-Id $main 'SubmitSource'
        $target -and !$target.Current.IsOffscreen -and $button -and !$button.Current.IsOffscreen -and
            $target.Current.BoundingRectangle.Bottom -le $button.Current.BoundingRectangle.Top -and
            [Math]::Abs($button.Current.BoundingRectangle.Top - $buttonBefore.Top) -le 1
    }
    Save-Evidence $main "workbench-${widthDip}x${heightDip}-scrolled.png"
    Write-Output "PASS WB02: submit stays in place and translation is reachable at ${widthDip}×${heightDip} DIP"
}
Set-WorkbenchSize 840 640
$sourceEdit = (By-Id $main 'WorkbenchSource').GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
$sourceEdit.SetValue("Release notes`r`nPinned images now show the current zoom.`r`nClick the percentage to return to actual size.")
Write-WorkbenchBounds 'Wide'
Save-Evidence $main 'workbench.png'
Set-WorkbenchSize 880 640
Write-WorkbenchBounds 'Design reference'
Save-Evidence $main 'workbench-design-size.png'
foreach ($id in 'GenerateNotes', 'FloatWorkbenchResult', 'PinWorkbenchResult', 'TranslateClipboard') {
    if (By-Id $main $id) { throw "Translation workbench still exposes: $id" }
}
Write-Output 'PASS GL04: source, translation, submit, and copy controls are present; removed controls are absent'
if (By-Id $main 'WorkbenchOptionsButton') {
    foreach ($id in 'ReturnToPinHomeButton', 'CaptureTranslate', 'TranslationSettingsButton',
        'RecognitionSettings', 'WorkbenchOptionsButton') {
        $control = By-Id $main $id
        if (!$control -or $control.Current.IsOffscreen) { throw "Missing toolbar command $id" }
    }
    if (!(By-Id $main 'SubmitSource').Current.IsEnabled -or
        !(By-Id $main 'CopyWorkbenchSource').Current.IsEnabled -or
        (By-Id $main 'CopyWorkbenchResult').Current.IsEnabled) {
        throw 'Edited draft did not expose the appropriate translation and copy states'
    }
}
$wideSource = (By-Id $main 'WorkbenchSource').Current.BoundingRectangle
$wideTarget = (By-Id $main 'WorkbenchTranslation').Current.BoundingRectangle
if ($wideTarget.Left -lt $wideSource.Right -or [Math]::Abs($wideTarget.Top - $wideSource.Top) -gt 3) {
    throw 'The wide workbench does not align the source and translation side by side'
}
if (!$NoPhysicalInput) {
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
}

$more = By-Id $main 'WorkbenchOptionsButton'
if ($more -and !$NoPhysicalInput) {
    $more.SetFocus()
    Send-Key 13 $main
    foreach ($id in 'OpenLogs', 'HideToTray') {
        $itemCondition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, $id))
        $null = Wait-For "visible workbench menu command $id" {
            $item = $desktop.FindFirst($desc, $itemCondition)
            $item -and !$item.Current.IsOffscreen
        }
    }
    [DodoTestInput]::keybd_event(27, 0, 0, [UIntPtr]::Zero)
    [DodoTestInput]::keybd_event(27, 0, 2, [UIntPtr]::Zero)
    $null = Wait-For 'Esc restores workbench menu trigger focus' {
        $element::FocusedElement.Current.AutomationId -eq 'WorkbenchOptionsButton'
    }
    Write-Output 'PASS WB01: Enter exposes the log and hide commands; Esc restores focus'
}

Test-Dialog 'TranslationSettingsButton' '翻译设置' 'settings-translation.png'
Test-Dialog 'RecognitionSettings' '图片识别设置' 'settings-recognition.png'

Set-WorkbenchSize 590 640
$null = Wait-For 'source and translation stack in the narrow viewport' {
    $narrowSource = (By-Id $main 'WorkbenchSource').Current.BoundingRectangle
    $narrowTarget = (By-Id $main 'WorkbenchTranslation').Current.BoundingRectangle
    [Math]::Abs($narrowTarget.Left - $narrowSource.Left) -le 3 -and $narrowTarget.Top -ge $narrowSource.Bottom
}
foreach ($id in 'CaptureTranslate', 'ReturnToPinHomeButton', 'RecognitionSettings') {
    $null = Wait-For "$id at narrow width" {
        $control = By-Id $main $id
        $control -and !$control.Current.IsOffscreen
    }
}
Write-WorkbenchBounds 'Narrow'
Save-Evidence $main 'workbench-narrow.png'
Write-Output "PASS UI01: key commands visible at 590 DIP"
if ($FixedWorkbenchActions) {
    Test-FixedWorkbenchActions 590 640
    Test-FixedWorkbenchActions 480 360
} elseif ($more) {
    $scroll = Get-WorkbenchScroll
    $scroll.SetScrollPercent(-1, 100)
    $null = Wait-For 'scroll exposes the submit action below the translation' {
        $control = By-Id $main 'SubmitSource'
        $control -and !$control.Current.IsOffscreen -and
            $control.Current.BoundingRectangle.Bottom -le $main.Current.BoundingRectangle.Bottom
    }
    Save-Evidence $main 'workbench-narrow-scrolled.png'
    Write-Output 'PASS WB02: vertical scrolling reaches the action below the translation'
}

Press-Button $main 'ReturnToPinHomeButton'
$null = Wait-For 'region command visible after returning from workbench' {
    $capture = By-Id $main 'CaptureDesktopButton'
    $capture -and !$capture.Current.IsOffscreen
}
if (By-Id $main 'HotKeySettings') {
    # Legacy build. Current tray entry is exercised by TrayDesktopSmoke.ps1 -ShortcutEditor.
    Test-Dialog 'HotKeySettings' '全局快捷键' 'settings-hotkeys.png'
}

if ($Capin) {
    $pattern = $main.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)
    $pattern.SetWindowVisualState([Windows.Automation.WindowVisualState]::Minimized)
    $null = Wait-For 'Capin minimized' {
        $pattern.Current.WindowVisualState -eq [Windows.Automation.WindowVisualState]::Minimized
    }
    $pattern.SetWindowVisualState([Windows.Automation.WindowVisualState]::Normal)
    $null = Wait-For 'Capin restored and interactive' {
        $pattern.Current.WindowVisualState -eq [Windows.Automation.WindowVisualState]::Normal -and
            (By-Id $main 'CaptureDesktopButton').Current.IsEnabled
    }
    Write-Output 'PASS CP02: startup can be minimized and restored through the native window pattern'
    $pattern.Close()
    if (!$app.WaitForExit(4000)) { throw 'Closing the Capin main window did not exit the test process' }
    Write-Output 'PASS CP02: closing the native main window exits the app'
}
