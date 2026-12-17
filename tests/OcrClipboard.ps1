# OCR tests may only claim an empty clipboard in a dedicated test session.
Add-Type -Path (Join-Path $PSScriptRoot 'OcrTestClipboard.cs')
