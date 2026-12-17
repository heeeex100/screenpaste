# 文件夹日期 OCR 验收

复用同一张 1399 × 681 的用户原 PNG。原图保存在本机临时目录，复验证据引用路径，不将图片提交到仓库。命令不使用系统剪贴板。

```powershell
$sdk = Join-Path $env:TEMP 'screenpaste-sdk-parts-10.0.404/sdk/dotnet.exe'
$png = Join-Path $env:TEMP 'codex-clipboard-4036f79c-67d8-4c4e-8379-c1991bf3fbbc.png'
$artifacts = 'obj/capin-date-ocr-e'
$fixture = 'obj/capin-date-ocr-old-assembly'
& $sdk build tests/Offline.csproj -c Release --artifacts-path $artifacts --source (Join-Path $env:USERPROFILE '.nuget/packages') -m:1 -nr:false -nologo
if ($LASTEXITCODE -ne 0) { throw 'Offline fixture build failed' }
Get-ChildItem "$artifacts/bin/Offline/release" -File |
    Where-Object Name -ne 'Windows.dll' |
    Copy-Item -Destination $fixture
& $sdk "$fixture/Offline.dll" --folder-ocr $png --baseline
& $sdk "$fixture/Offline.dll" --folder-ocr $png
```

旧版夹具目录在覆盖或更新便携包前保留旧包的 `Windows.dll`，并从 `obj/capin-date-ocr-e/bin/Offline/release` 复制其他测试文件。默认严格模式用于确认旧包确实失败。加 `--baseline` 可保留逐行详情和计数，方便对比。

最终包复验复制同一构建的离线测试输出，再使用已发布便携包的 OCR 程序集。

```powershell
$finalFixture = New-Item -ItemType Directory -Force 'obj/capin-date-ocr-final-assembly'
Copy-Item "$artifacts/bin/Offline/release/*" -Destination $finalFixture.FullName
Copy-Item 'dist/Screenpaste-win-x64/Windows.dll' -Destination $finalFixture.FullName -Force
$finalTests = Join-Path $finalFixture.FullName 'Offline.dll'
& $sdk $finalTests --folder-ocr $png
& $sdk $finalTests --folder-icon-ocr $png
& $sdk $finalTests --folder-ocr-scale $png
```

日期预期是 `2026/11/30 9:53`，13 行均精确匹配。先使用原图空间范围找每一行的日期词框，再用最早索引至最晚索引末尾直接截取 `Layout.Text`。按词框顺序用空格拼接会掩盖原文缺空格，先替换全角冒号也会掩盖错误。数字一致性仅供诊断。主断言同时检查名称、类型、相邻范围、图标误框和原图像素坐标。

旧包实测 13 行均为 `2026/11/309：53`，精确日期 0/13，数字一致 13/13。基线模式正常退出，严格模式按日期断言失败。整图、名称列、单行字名紧裁名称各 13/13，相邻范围 12/12，文件夹类型 13/13，图标误框 0。

最终包在 Windows 11 build 26300 上使用 `dist/Screenpaste-win-x64/Windows.dll` 复跑，三项严格用例均退出 0。原图日期精确 13/13，整图、名称列、单行紧裁名称及类型各 13/13，相邻范围 12/12，图标误框 0，重复识别的原文与词框一致。原图和合成浅底的含图标单行及整列各 13/13，图标误框均为 0。1.75×（2448 × 1192）及 2×（2798 × 1362）的整图名称、名称列、日期数值和类型均 13/13，整图词框均在各自输入的物理像素边界内。

放大用例只核对日期数值。原样分隔符由原尺寸严格用例检查。本轮使用离线程序集夹具，无鼠标、实际屏幕框选、系统剪贴板或其他 Windows 环境实测。完整验收见 [Acceptance.md](../../tests/Acceptance.md#文件夹日期分隔符验收)。
