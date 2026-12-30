#requires -Version 7.2
[CmdletBinding()]
param(
    [string] $Sdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' })
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

function Invoke-CheckedTool {
    param([string] $Tool, [string[]] $Arguments)
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Tool failed with exit code $LASTEXITCODE" }
}

function Confirm-ArtifactHash([string]$File, [string]$Digest) {
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ne $Digest) {
        throw "SHA-256 mismatch for $File"
    }
}

function Get-CompileApi {
    $aar = 'build\deps\api-102.0.0.aar'
    $api = 'build\deps\xposed-api-102.jar'
    if (!(Test-Path -LiteralPath $api)) {
        if (!(Test-Path -LiteralPath $aar)) {
            Invoke-WebRequest -Uri 'https://repo.maven.apache.org/maven2/io/github/libxposed/api/102.0.0/api-102.0.0.aar' -OutFile $aar -TimeoutSec 60
        }
        Confirm-ArtifactHash $aar '423484A6E1807E7A423C4B88FCD8176D104318259D91791877FED88FE91479D0'
        $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $aar).ProviderPath)
        try {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('classes.jar'), (Join-Path $PSScriptRoot $api))
        } finally { $zip.Dispose() }
    }
    Confirm-ArtifactHash $api 'A515DD7A53CD7A47C05E101DFF77D61ACB3091A97B20A885B9EA3494412DB985'
    return $api
}

function Protect-ModuleApk([string]$SignTool,[string]$InputApk,[string]$ResultApk) {
    # Each Windows account owns its own update key. Neither the secret nor the key is in the project.
    $keyDir = Join-Path $HOME '.android\nx809j-optimization-release'
    New-Item -ItemType Directory -Path $keyDir -Force | Out-Null
    $keystore = Join-Path $keyDir 'module.p12'
    $secret = Join-Path $keyDir 'password.dpapi'
    $old = $env:REDMAGIC_MODULE_SIGN_PASS
    try {
        if (!(Test-Path -LiteralPath $secret)) {
            if (Test-Path -LiteralPath $keystore) { throw 'Cannot unlock local update key. Key left intact.' }
            $generated = [Convert]::ToBase64String([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
            ConvertTo-SecureString -String $generated -AsPlainText -Force | ConvertFrom-SecureString |
                Set-Content -LiteralPath $secret -Encoding ascii -NoNewline
        }
        $secured = Get-Content -LiteralPath $secret -Raw | ConvertTo-SecureString
        $env:REDMAGIC_MODULE_SIGN_PASS = [System.Net.NetworkCredential]::new('', $secured).Password
        if (!(Test-Path -LiteralPath $keystore)) {
            Invoke-CheckedTool 'keytool' @('-genkeypair','-alias','module','-keystore',$keystore,
                '-storetype','PKCS12','-storepass:env','REDMAGIC_MODULE_SIGN_PASS','-keyalg','RSA',
                '-keysize','3072','-validity','10000','-dname','CN=NX809J Optimization')
        }
        Invoke-CheckedTool $SignTool @('sign','--ks',$keystore,'--ks-key-alias','module',
            '--ks-pass','env:REDMAGIC_MODULE_SIGN_PASS','--v4-signing-enabled','false','--out',$ResultApk,$InputApk)
    } finally { $env:REDMAGIC_MODULE_SIGN_PASS = $old }
}

Push-Location -LiteralPath $PSScriptRoot
try {
    $bt = Join-Path $Sdk 'build-tools\36.0.0'
    $android = @('android-36','android-37.0','android-35') |
        ForEach-Object { Join-Path $Sdk "platforms\$_\android.jar" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (!$android) { throw 'Android SDK platform 36, 37.0 or 35 is required.' }
    $aapt = Join-Path $bt 'aapt2.exe'
    $align = Join-Path $bt 'zipalign.exe'
    $sign = Join-Path $bt 'apksigner.bat'
    $job = Join-Path 'build' ('run-' + [Guid]::NewGuid().ToString('N').Substring(0,10))
    $main = 'app\src\main'
    $dest = 'dist\RedMagicGemini-1.3.0-api102.apk'
    New-Item -ItemType Directory -Path 'build\deps','dist',"$job\classes","$job\tests","$job\dex" -Force | Out-Null
    $api = Get-CompileApi
    $sources = @(Get-ChildItem -LiteralPath "$main\java" -File -Recurse -Filter '*.java' | Select-Object -ExpandProperty FullName)
    $tests = @(Get-ChildItem -LiteralPath 'tests' -File -Recurse -Filter '*.java' | Select-Object -ExpandProperty FullName)
    Invoke-CheckedTool 'javac' (@('--release','8','-encoding','UTF-8','-cp',"$android;$api",'-d',"$job\classes") + $sources)
    Invoke-CheckedTool 'javac' (@('--release','17','-encoding','UTF-8','-cp',"$job\classes;$api;$android",'-d',"$job\tests") + $tests)
    Invoke-CheckedTool 'java' @('-ea','-cp',"$job\tests;$job\classes;$api;$android",'dev.nx809j.gemini.ModuleTest')
    Invoke-CheckedTool 'java' @('-ea','-Dtest.alreadyUnlocked=true','-cp',"$job\tests;$job\classes;$api;$android",'dev.nx809j.gemini.ModuleTest')
    Invoke-CheckedTool 'java' @('-ea','-cp',"$job\tests;$job\classes;$api;$android",'dev.nx809j.gemini.BindingRecoveryTest')
    Invoke-CheckedTool $aapt @('compile','--dir',"$main\res",'-o',"$job\resources.zip")
    Invoke-CheckedTool $aapt @('link','-o',"$job\base.apk",'-I',$android,'--manifest',"$main\AndroidManifest.xml","$job\resources.zip")
    Invoke-CheckedTool 'jar' @('cf',"$job\code.jar",'-C',"$job\classes",'.')
    Invoke-CheckedTool (Join-Path $bt 'd8.bat') @('--min-api','31','--lib',$android,'--classpath',$api,
        '--output',"$job\dex","$job\code.jar")
    # Fixed ZIP timestamps keep the signed APK stable across checkouts with the same tools and key.
    Invoke-CheckedTool 'jar' @('--update','--file',"$job\base.apk",'--date=2000-01-01T00:00:00Z',
        '-C',"$job\dex",'classes.dex','-C',"$main\resources",'META-INF/xposed')
    Invoke-CheckedTool $align @('-f','4',"$job\base.apk","$job\aligned.apk")
    Protect-ModuleApk $sign "$job\aligned.apk" "$job\signed.apk"
    Invoke-CheckedTool $align @('-c','4',"$job\signed.apk")
    Invoke-CheckedTool $sign @('verify','--verbose','--print-certs',"$job\signed.apk")
    Invoke-CheckedTool 'python' @('-X','utf8','tools\audit.py',"$job\signed.apk",$aapt)
    Copy-Item -LiteralPath "$job\signed.apk" -Destination $dest -Force
    Write-Host "APK $dest"
    Write-Host "SHA-256 $((Get-FileHash -LiteralPath $dest).Hash)"
} finally { Pop-Location }
