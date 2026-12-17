# The caller owns a separate target window and a separate product process.
. (Join-Path $PSScriptRoot 'OcrClipboard.ps1')
$expected = "Read this page`nSave your work"
$marker = 'screenpaste-qa-' + [guid]::NewGuid().ToString()
$p1 = [Windows.Point]::new($rect.Left + 12, $rect.Top + 42)
$p2 = [Windows.Point]::new($rect.Right - 12, $rect.Bottom - 54)

function Open-OcrPin($pattern) {
    [CaptureTarget]::SetPattern($pattern)
    $null = Wait-For 'OCR target visible' {
        ($element::FromPoint($p1)).Current.ProcessId -eq $PID -and ($element::FromPoint($p2)).Current.ProcessId -eq $PID
    }
    Press-Button $main 'CaptureDesktopButton'
    $null = Wait-For 'OCR capture overlay' { Window-ById 'DesktopCaptureWindow' }
    [CaptureTarget]::HideTarget()
    $overlay = Wait-For 'frozen OCR target' { Get-TestOverlay $center }
    Focus-Window $overlay
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    Drag-Between $p1 $p2
    if ($RegionPinBehavior -ne 'Release') { Press-Button $overlay 'DesktopCaptureConfirmButton' }
    Wait-For 'OCR pin opened' { Window-ById 'PinWindow' }
}
function Write-Marker {
    $testClipboard.SetMarker($marker)
}
function Get-OriginalText($pin) {
    $field = By-Id $pin 'PinnedRecognitionText'
    if (!$field -or $field.Current.IsOffscreen) { return '' }
    $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
}
function Open-OcrOriginal($pin) {
    if ($LegacyPinGrip) {
        Press-Button $pin 'RecognizePinButton'
        return
    }

    Press-Button $pin 'PinOptionsButton'
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinViewRecognizedText'))
    $item = Wait-For 'view original OCR menu item' { $desktop.FindFirst($desc, $condition) }
    $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
$testClipboard = [OcrTestClipboard]::new($targetHwnd, $app.Id)
$recognitionFailure = $null
try {
    $textPin = Open-OcrPin 1
    Write-Marker
    Open-OcrOriginal $textPin
    $null = Wait-For 'recognition to finish' {
        $status = (By-Id $textPin 'PinnedRecognitionStatus').Current.Name
        $status -and $status -ne '正在识别…'
    }
    $recognized = Get-OriginalText $textPin
    if (($recognized -replace "`r`n","`n") -cne $expected) {
        $status = (By-Id $textPin 'PinnedRecognitionStatus').Current.Name
        $spacingOnly = ($recognized -replace '\s','') -ceq ($expected -replace '\s','')
        $recognitionFailure = "Two-line OCR mismatch. Status: $status. Length: $($recognized.Length). Only whitespace differs: $spacingOnly"
        $words = @('Read','this','page','Save','your','work')
        $matches = @($words | Where-Object { $recognized -match $_ })
        if ($matches.Count -ge 4 -and $recognized.Length -le 35) {
            $recognitionFailure += ' Synthetic target transcription: ' + ($recognized -replace '[\r\n]+',' / ')
        }
    }
    if ($LegacyPinGrip) {
        $null = Wait-For 'automatic OCR clipboard copy' { [Windows.Forms.Clipboard]::GetText() -ceq $recognized }
        Write-Marker
    } elseif ([Windows.Forms.Clipboard]::GetText() -cne $marker) {
        throw 'Viewing recognized text unexpectedly wrote to the clipboard'
    }
    Press-Button $textPin 'CopyRecognizedTextButton'
    $null = Wait-For 'manual OCR clipboard copy' { [Windows.Forms.Clipboard]::GetText() -ceq $recognized }
    if (!$recognitionFailure) { Save-Evidence $textPin 'recognized-target.png' }
    Press-Button $textPin 'ClosePinButton'
    $null = Wait-For 'OCR text pin closed' { !(Window-ById 'PinWindow') }
    Write-Output 'Verified clipboard behavior for viewing and explicitly copying recognized text'
    $blankPin = Open-OcrPin 2
    Write-Marker
    Open-OcrOriginal $blankPin
    Expect-Text $blankPin 'PinnedRecognitionStatus' '未识别到文字。'
    if ([Windows.Forms.Clipboard]::GetText() -cne $marker) { throw 'Empty recognition replaced the marker' }
    if (Get-OriginalText $blankPin) {
        throw 'Blank recognition returned nonempty text'
    }
    $copy = By-Id $blankPin 'CopyRecognizedTextButton'
    if ($copy -and !$copy.Current.IsOffscreen -and $copy.Current.IsEnabled) { throw 'Blank pin offers copy' }
    Press-Button $blankPin 'ClosePinButton'
    Write-Output 'PASS O02: blank target returned empty; clipboard marker preserved and retry available'
    if ($recognitionFailure) { throw $recognitionFailure }
    Write-Output 'PASS O01: both expected lines recognized exactly'
} finally {
    $testClipboard.Dispose()
    Write-Output 'Restored empty test clipboard'
}
