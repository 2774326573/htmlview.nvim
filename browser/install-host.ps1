[CmdletBinding()]
param([switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$hostName = 'io.htmlview.nvim'
$registry = "HKCU:\Software\Google\Chrome\NativeMessagingHosts\$hostName"
$directory = Join-Path $env:LOCALAPPDATA 'htmlview.nvim\NativeMessaging'
$manifest = Join-Path $directory "$hostName.json"
$exe = Join-Path $PSScriptRoot 'bin\Release\net10.0-windows\HtmlView.Browser.exe'
if (Test-Path -LiteralPath $registry) {
    $existing = (Get-Item -LiteralPath $registry).GetValue('')
    if ($existing -and $existing -ne $manifest) { throw "Another HTMLView host owns $registry" }
}
if ($Uninstall) {
    if (Test-Path -LiteralPath $registry) { Remove-Item -LiteralPath $registry }
    if (Test-Path -LiteralPath $manifest) { Remove-Item -LiteralPath $manifest }
    return
}
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Build the browser project in Release mode first.' }
$origin = 'chrome-extension://nbhmadoijmgmlpbhjakjcpfickjfggii/'
$body = [ordered]@{
    name=$hostName
    description='HTMLView for Neovim'
    path=$exe
    type='stdio'
    allowed_origins=@($origin)
}
New-Item -ItemType Directory -Path $directory -Force | Out-Null
[IO.File]::WriteAllText($manifest,($body | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
if (!(Test-Path -LiteralPath $registry)) { New-Item -Path $registry -Force | Out-Null }
Set-Item -LiteralPath $registry -Value $manifest
Write-Output "Registered $hostName for current user at $manifest"
