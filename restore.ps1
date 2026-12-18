# Восстановление всех проектов и системы Claude на новом компьютере Windows.
# Запуск (PowerShell):  irm https://raw.githubusercontent.com/<владелец>/vosstanovlenie/main/restore.ps1 | iex
# Можно запускать повторно: сделанные шаги пропускаются.
$ErrorActionPreference = 'Stop'
$Base = 'https://raw.githubusercontent.com/igorikkkk/vosstanovlenie/main'
$Distro = 'Ubuntu'
function Say($t) { Write-Host "`n>>> $t" -ForegroundColor Cyan }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)

$have = (wsl.exe -l -q 2>$null | ForEach-Object { $_ -replace "`0", '' }) -contains $Distro
if (-not $have) {
  if (-not $isAdmin) {
    Say 'Нужны права администратора, чтобы поставить WSL. Подтверди запрос Windows.'
    $self = "irm $Base/restore.ps1 | iex"
    Start-Process powershell -Verb RunAs -ArgumentList '-NoExit', '-Command', $self
    return
  }
  Say 'Ставлю WSL и Ubuntu (10-20 минут)'
  wsl.exe --install -d $Distro --no-launch
  if ($LASTEXITCODE -ne 0 -or -not ((wsl.exe -l -q 2>$null | ForEach-Object { $_ -replace "`0", '' }) -contains $Distro)) {
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' 'Vosstanovlenie' `
      "powershell -NoExit -Command `"irm $Base/restore.ps1 | iex`""
    Say 'Нужна перезагрузка. После неё восстановление продолжится само. Перезагрузи компьютер.'
    return
  }
}

Say 'Готовлю Ubuntu: программы и пользователь machenike'
$tmp = Join-Path $env:TEMP 'vosstanovlenie'; New-Item -ItemType Directory -Force $tmp | Out-Null
foreach ($f in 'restore-root.sh', 'restore-wsl.sh') { Invoke-WebRequest "$Base/$f" -OutFile (Join-Path $tmp $f) -UseBasicParsing }
$wslTmp = (wsl.exe -d $Distro -u root -- wslpath -a ($tmp -replace '\\', '/')).Trim()
wsl.exe -d $Distro -u root -- bash -c "tr -d '\r' < '$wslTmp/restore-root.sh' | bash"
if ($LASTEXITCODE -ne 0) { throw 'Подготовка Ubuntu не удалась, см. сообщения выше' }
wsl.exe --terminate $Distro

Say 'Восстанавливаю систему Claude и проекты (1-2 часа, зависит от интернета)'
wsl.exe -d $Distro -u machenike -- bash -c "tr -d '\r' < '$wslTmp/restore-wsl.sh' > ~/restore-wsl.sh && bash ~/restore-wsl.sh"
Say 'Окно можно закрыть, когда выше написано «Готово».'
