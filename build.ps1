$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $out = Join-Path $PSScriptRoot 'dist\ZUA-CampusNet-1.3.0.exe'
    New-Item -ItemType Directory -Path dist -Force | Out-Null
    $files = @('src/app/CampusNet-GUI.ps1','src/app/report.ps1','src/runtime/login.ps1',
        'src/runtime/install-lib.ps1','src/runtime/portal-lib.ps1','src/runtime/test.ps1','LICENSE')
    $resources = foreach ($f in $files) {
        if ($f.EndsWith('.ps1')) {
            $errors = $null
            [void][Management.Automation.Language.Parser]::ParseFile((Resolve-Path $f).Path,[ref]$null,[ref]$errors)
            if ($errors) { throw ($errors -join [Environment]::NewLine) }
        }
        '/resource:' + $f.Replace('/','\') + ',' + [IO.Path]::GetFileName($f)
    }
    & $compiler /nologo /target:winexe /platform:anycpu /optimize+ /reference:System.Windows.Forms.dll "/out:$out" @resources packaging\Launcher.cs
    if ($LASTEXITCODE) { throw 'Compilation failed' }
    $test = Start-Process -FilePath $out -ArgumentList '--self-test' -WindowStyle Hidden -Wait -PassThru
    if ($test.ExitCode) { throw "EXE self-test failed: $($test.ExitCode)" }
    'EXE self-test passed'
    Get-FileHash -LiteralPath $out | Format-List Hash,Path
} finally { Pop-Location }
