param(
    [switch]$Test,
    [string]$Player,
    [string]$Version,
    [string]$Output
)
$ErrorActionPreference='Stop'
$kit=Split-Path $PSScriptRoot
$sourceRoot=Split-Path $kit
$root=Split-Path $sourceRoot
if(!$Player){$Player="$root/native/target/release/mochy-native.exe"}
$playerPath=(Resolve-Path $Player).Path

# Default to native/Cargo.toml when no release tag version is passed, so local and CI builds stay in sync.
if(!$Version){
    $cargoToml=Get-Content "$root/native/Cargo.toml" -Raw
    if($cargoToml -match '(?m)^version\s*=\s*"([^"]+)"'){$Version=$Matches[1]}else{$Version='0.1.0'}
}
$Version=$Version.Trim().TrimStart('v','V')
$verParts=@($Version -split '[^0-9]+' | Where-Object {$_ -ne ''})
$asmParts=@(0,0,0,0)
for($i=0;$i -lt [Math]::Min(4,$verParts.Count);$i++){$asmParts[$i]=[Math]::Min(65535,[int]$verParts[$i])}
$assemblyVersion=($asmParts -join '.')

$target=if($Output){
    if([IO.Path]::IsPathRooted($Output)){$Output}else{Join-Path (Get-Location).Path $Output}
}else{
    "$root/dist/Mochy-Desktop-Setup-x64.exe"
}

Push-Location $PSScriptRoot
$cleanup=@()
try{
$csc="$env:windir/Microsoft.NET/Framework64/v4.0.30319/csc.exe"
if(!(Test-Path sdk)){
 curl.exe -fsSL https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.2903.40/microsoft.web.webview2.1.0.2903.40.nupkg -o sdk.zip
 if((Get-FileHash sdk.zip).Hash -ne 'EF128016DD1E51C59178C827ED5B8AA3322C57AFA8675D930F8109505542AD74'){throw 'SDK'}
 Expand-Archive sdk.zip sdk
}
$id=if($Test){"MochyQA-"+[guid]::NewGuid().ToString('N')}else{''}
$folder=if($Test){'qa-r8'}else{"dist-"+[guid]::NewGuid().ToString("N")}
$out=(New-Item -ItemType Directory -Force $folder).FullName
if(!$Test){$cleanup+=$out}
$web=(New-Item -ItemType Directory -Force "$out/web").FullName
$lib="sdk/lib/net462"
foreach($dll in "$lib/Microsoft.Web.WebView2.Core.dll","$lib/Microsoft.Web.WebView2.WinForms.dll","sdk/runtimes/win-x64/native/WebView2Loader.dll"){
 if((Get-AuthenticodeSignature $dll).Status -ne 'Valid'){throw $dll}
 Copy-Item $dll $out
}
Copy-Item sdk/LICENSE.txt "$out/WebView2-LICENSE.txt"
Copy-Item sdk/NOTICE.txt "$out/WebView2-NOTICE.txt"
Copy-Item "$kit/assets","$kit/src" $web -Recurse -Force
Copy-Item bridge.js $web
(Get-Content "$kit/index.html" -Raw).Replace('<head>',('<head><meta http-equiv="Content-Security-Policy" content="default-src ''self''; object-src ''none''; base-uri ''none''; connect-src ''none''; frame-src ''none''; style-src ''self'' ''unsafe-inline''"><script src="bridge.js"></script>'))|Set-Content "$web/index.html" -Encoding utf8NoBOM
(Get-Content "$kit/styles.css" -Raw)+[Environment]::NewLine+(Get-Content native.css -Raw)|Set-Content "$web/styles.css" -Encoding utf8NoBOM
if((Get-AuthenticodeSignature $playerPath).Status -ne "NotSigned"){throw "R8 requires an unsigned player"}
$hash=(Get-FileHash $playerPath).Hash
$length=(Get-Item $playerPath).Length
$safeVer=$Version.Replace('\','\\').Replace('"','\"')
"static class Build {public const string Hash=""$hash"",TestId=""$id"",Version=""$safeVer"",AssemblyVersion=""$assemblyVersion"";public const long Length=$length;}"|Set-Content Build.cs
$src=[IO.File]::OpenRead($playerPath)
$dst=[IO.File]::Create("$PWD/player.gz")
$gz=[IO.Compression.GZipStream]::new($dst,[IO.Compression.CompressionLevel]::Fastest)
try{$src.CopyTo($gz)}finally{$gz.Dispose();$src.Dispose()}
$flags=@('/nologo','/optimize+','/platform:x64','/target:winexe','/codepage:65001',"/win32icon:$root/native/assets/app-icons/icon.ico",'/r:System.Windows.Forms.dll','/r:System.Drawing.dll','/r:Microsoft.CSharp.dll','/r:System.IO.Compression.dll','/r:System.IO.Compression.FileSystem.dll')
if($Test){$flags+='/define:TEST'}
& "$sourceRoot/Mochy-Desktop-Uninstaller-Kit/windows/package.ps1"
if($LASTEXITCODE){throw 'Remove'}
$common=@('/r:System.Web.Extensions.dll','/resource:player.gz,player','/resource:Remove.exe,remove','Build.cs','Engine.cs','Product.cs')
& $csc @flags "/out:$out/Host.exe" "/r:$lib/Microsoft.Web.WebView2.Core.dll" "/r:$lib/Microsoft.Web.WebView2.WinForms.dll" @common Host.cs
if($LASTEXITCODE){throw 'Host'}
if($Test){
 & $csc @flags /target:exe "/out:$out/Tests.exe" @common Tests.cs
 if($LASTEXITCODE){throw 'Tests'}
}else{
 [void][IO.Directory]::CreateDirectory((Split-Path $target -Parent))
 $pack="$PWD/package-$([guid]::NewGuid()).zip"
 $cleanup+=$pack
 [IO.Compression.ZipFile]::CreateFromDirectory($out,$pack,[IO.Compression.CompressionLevel]::NoCompression,$false)
 & $csc @flags "/out:$target" "/resource:$pack,package" Bootstrap.cs Build.cs
 if($LASTEXITCODE){throw 'Bootstrap'}
 & "$PSScriptRoot/Verify-R8.ps1" -Installer $target -ExpectedPlayer $hash
 Get-FileHash $target|Format-List
}
}finally{
 if(!$Test){
  foreach($item in $cleanup){if(Test-Path $item){Remove-Item $item -Recurse -Force -ErrorAction SilentlyContinue}}
  Get-ChildItem "$PWD/remove-*" -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  foreach($temp in "player.gz","Remove.exe"){if(Test-Path "$PWD/$temp"){Remove-Item "$PWD/$temp" -Force -ErrorAction SilentlyContinue}}
 }
 Pop-Location
}
