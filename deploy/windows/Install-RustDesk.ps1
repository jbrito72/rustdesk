<#
.SYNOPSIS
  Instala RustDesk en una PC Windows, la apunta a un servidor propio y deja el acceso desatendido listo.

.DESCRIPTION
  1. Comprueba red (DNS, TCP 21116/21117 y la API si se indica).
  2. Descarga (o usa) el instalador, verifica su SHA-256 y su firma Authenticode.
  3. Instala en silencio (servicio de Windows: arranca con el equipo y maneja UAC).
  4. Configura servidor de ID, llave pública, API y desactiva la búsqueda de actualizaciones.
     Acceso desatendido: solo contraseña permanente (sin botón "Aceptar" ni contraseña temporal)
     y sin acceso directo por IP (todo pasa por el servidor propio).
  5. Pone la contraseña permanente y lee el ID. Por defecto la PIDE al empezar (dos veces, sin mostrarla):
     así no queda escrita en el script, en la línea de comandos ni en el historial de PowerShell.
     Con -RandomPassword genera una aleatoria distinta por equipo.
  6. Guarda el ID en un archivo protegido (solo Administradores/SYSTEM). La contraseña solo se escribe
     en ese archivo si fue aleatoria (-RandomPassword). Nunca se imprime.

  Los comandos `--silent-install`, `--option`, `--password` y `--get-id` salen del código del cliente
  (src/core_main.rs); requieren RustDesk instalado y privilegios de administrador.

.PARAMETER Server   Servidor de ID/relay (hbbs/hbbr), p. ej. rd.ejemplo.com
.PARAMETER Key      Llave pública del servidor (contenido de id_ed25519.pub)
.PARAMETER Api      URL de la API/panel (opcional), p. ej. https://panel.ejemplo.com
.PARAMETER InstallerPath  Instalador local (.exe) en vez de descargar el oficial.
.PARAMETER Version  Versión oficial a descargar (por defecto 1.5.3).
.PARAMETER ExpectedSha256  SHA-256 esperado del instalador. Para 1.5.3 oficial ya viene incluido.
.PARAMETER RandomPassword  Genera una contraseña aleatoria de 20 caracteres en vez de pedirla
                  (se guarda en el archivo protegido). Sin este parámetro se pide por teclado.
.PARAMETER OutDir   Carpeta donde dejar el archivo con el ID (por defecto, junto al script).
.PARAMETER AllowUnsigned  Permite instaladores sin firma válida (p. ej. tu propia compilación).
.PARAMETER KeepUpdateCheck  No desactiva la búsqueda de actualizaciones.
.PARAMETER SkipNetworkCheck Continúa aunque falle la comprobación de red.

.EXAMPLE
  .\Install-RustDesk.ps1 -Server rd.ejemplo.com -Key 'AbC...=' -Api https://panel.ejemplo.com
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Server,
    [Parameter(Mandatory)][string]$Key,
    [string]$Api = '',
    [string]$InstallerPath = '',
    [string]$Version = '1.5.3',
    [string]$ExpectedSha256 = '',
    [switch]$RandomPassword,
    [string]$OutDir = '',
    [switch]$AllowUnsigned,
    [switch]$KeepUpdateCheck,
    [switch]$SkipNetworkCheck,
    [switch]$Elevated
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# SHA-256 publicado por GitHub para el instalador oficial rustdesk-1.5.3-x86_64.exe
$OfficialSha256 = @{ '1.5.3' = '523ba0efbf62a21739961b62c7daaffb44d3da86139c546b364fd4e1333ed249' }

function Write-Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok([string]$m)   { Write-Host "    OK  $m" -ForegroundColor Green }
function Write-Warn2([string]$m){ Write-Host "    !!  $m" -ForegroundColor Yellow }

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function New-RandomPassword([int]$Length = 20) {
    # sin caracteres ambiguos (0/O, 1/l/I) y solo alfanumérico: sin problemas de comillas en la línea de comandos
    $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789'.ToCharArray()
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 4
        $out = New-Object System.Text.StringBuilder
        while ($out.Length -lt $Length) {
            $rng.GetBytes($bytes)
            $n = [BitConverter]::ToUInt32($bytes, 0)
            # descarta valores que sesgarían la distribución
            if ($n -lt ([uint32]::MaxValue - ([uint32]::MaxValue % $alphabet.Length))) {
                [void]$out.Append($alphabet[$n % $alphabet.Length])
            }
        }
        return $out.ToString()
    } finally { $rng.Dispose() }
}

function ConvertFrom-SecureText([Security.SecureString]$Secure) {
    # SecureString -> texto, liberando la copia en memoria no administrada
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Read-PermanentPassword([int]$MinLength = 12) {
    # Pide la contraseña dos veces sin mostrarla; no queda en el script, la línea de comandos ni el historial
    for ($try = 1; $try -le 3; $try++) {
        $first = ConvertFrom-SecureText (Read-Host 'Contraseña permanente (no se ve al escribir; puedes pegarla)' -AsSecureString)
        if ($first.Length -lt $MinLength) { Write-Warn2 "Muy corta: mínimo $MinLength caracteres."; continue }
        $second = ConvertFrom-SecureText (Read-Host 'Repítela' -AsSecureString)
        # comparación exacta: distingue mayúsculas y minúsculas
        if (-not [string]::Equals($first, $second, [StringComparison]::Ordinal)) { Write-Warn2 'No coinciden.'; continue }
        return $first
    }
    throw 'No se ingresó una contraseña válida (3 intentos).'
}

function ConvertTo-NativeArg([string]$Value) {
    # Start-Process une los argumentos con espacios SIN comillas: un valor con espacios o comillas
    # (p. ej. una contraseña) se partiría. Se cita con las reglas de Windows (CommandLineToArgvW).
    if ($Value -and $Value -notmatch '[\s"]') { return $Value }
    $bs = [char]92
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $pending = 0
    foreach ($c in $Value.ToCharArray()) {
        if ($c -eq $bs) { $pending++; continue }
        if ($c -eq [char]34) {
            # las barras antes de una comilla se duplican y la comilla se escapa
            [void]$sb.Append($bs, 2 * $pending + 1).Append('"')
            $pending = 0
            continue
        }
        if ($pending) { [void]$sb.Append($bs, $pending); $pending = 0 }
        [void]$sb.Append($c)
    }
    # las barras finales se duplican para no escapar la comilla de cierre
    [void]$sb.Append($bs, 2 * $pending).Append('"')
    return $sb.ToString()
}

function Invoke-Rd([string]$Exe, [string[]]$Arguments, [bool]$Fallback = $true) {
    # RustDesk es una aplicación "de ventana": su salida no llega a la consola, por eso se redirige a archivos
    $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
    try {
        $quoted = @($Arguments | ForEach-Object { ConvertTo-NativeArg $_ })
        $p = Start-Process -FilePath $Exe -ArgumentList $quoted -NoNewWindow -PassThru `
             -RedirectStandardOutput $o -RedirectStandardError $e
        if (-not $p.WaitForExit(60000)) {
            try { $p.Kill() } catch { }
            throw "RustDesk no respondió a '$($Arguments[0])' en 60 s."
        }
        $text = ((Get-Content -Raw -LiteralPath $o -ErrorAction SilentlyContinue) + '').Trim()
        if (-not $text -and $Fallback) {
            # alternativa (solo lecturas): forzar la espera con una tubería
            $text = ((& $Exe @Arguments 2>&1 | Out-String) + '').Trim()
        }
        return $text
    } finally { Remove-Item -LiteralPath $o, $e -Force -ErrorAction SilentlyContinue }
}

function Set-RdOption([string]$Exe, [string]$Name, [string]$Value, [bool]$Secret = $false, [string[]]$Accept = @()) {
    # $Accept: otras lecturas válidas (p. ej. '' cuando el valor coincide con el de por defecto y no se guarda)
    $ok = @($Value) + $Accept
    for ($i = 1; $i -le 12; $i++) {
        [void](Invoke-Rd $Exe @('--option', $Name, $Value) $false)
        $now = Invoke-Rd $Exe @('--option', $Name)
        if ($ok -ccontains $now) { return }
        Start-Sleep -Seconds 5      # el servicio puede estar arrancando todavía
    }
    $shown = if ($Secret) { $Value.Substring(0, [Math]::Min(6, $Value.Length)) + '...' } else { $Value }
    throw "No se pudo fijar la opción '$Name' = '$shown' (el servicio de RustDesk no respondió)."
}

# --- elevación automática ----------------------------------------------------------------------
if (-not (Test-IsAdmin)) {
    Write-Host 'Se necesitan privilegios de administrador; solicitando elevación...' -ForegroundColor Yellow
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath), '-Elevated')
    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Key -eq 'Elevated') { continue }
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($kv.Value.IsPresent) { $argList += "-$($kv.Key)" }
        } else {
            $argList += "-$($kv.Key)"; $argList += ('"{0}"' -f ($kv.Value -replace '"', '\"'))
        }
    }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
    exit 0
}

$downloaded = $false
$installer = ''
$Password = ''
$code = 1
try {
    $Server = $Server.Trim(); $Key = $Key.Trim(); $Api = $Api.Trim().TrimEnd('/')
    if ($Server -notmatch '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$') { throw "Servidor inválido: '$Server'" }
    if ($Key -notmatch '^[A-Za-z0-9+/]{43}=$') { throw 'La llave no parece una llave pública ed25519 (44 caracteres base64).' }
    if ($Api -and $Api -notmatch '^https?://') { throw 'La API debe empezar por http:// o https://' }
    if (-not $OutDir) { $OutDir = Split-Path -Parent $PSCommandPath }
    if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # 0) contraseña: se pide al principio para poder dejar el script trabajando solo ----------------
    $generated = $false
    if ($RandomPassword) {
        $Password = New-RandomPassword 20; $generated = $true
    } else {
        Write-Step 'Contraseña permanente para el acceso desatendido'
        $Password = Read-PermanentPassword 12
        Write-Ok 'contraseña recibida (no se muestra ni se guarda en archivos)'
    }

    # 1) red -------------------------------------------------------------------------------------
    Write-Step "Comprobando red hacia $Server"
    $netOk = $true
    try { $ips = [System.Net.Dns]::GetHostAddresses($Server); Write-Ok "DNS: $($ips[0].IPAddressToString)" }
    catch { $netOk = $false; Write-Warn2 "No resuelve $Server" }
    foreach ($port in 21116, 21117) {
        $r = Test-NetConnection -ComputerName $Server -Port $port -WarningAction SilentlyContinue
        if ($r.TcpTestSucceeded) { Write-Ok "TCP $port abierto" } else { $netOk = $false; Write-Warn2 "TCP $port bloqueado" }
    }
    if ($Api) {
        try { $resp = Invoke-WebRequest -Uri "$Api/api/login-options" -UseBasicParsing -TimeoutSec 15; Write-Ok "API responde ($($resp.StatusCode))" }
        catch { $netOk = $false; Write-Warn2 "La API $Api no respondió" }
    }
    if (-not $netOk -and -not $SkipNetworkCheck) {
        throw 'La comprobación de red falló. Revisa firewall/DNS (o usa -SkipNetworkCheck).'
    }

    # 2) instalador ------------------------------------------------------------------------------
    if ($InstallerPath) {
        if (-not (Test-Path -LiteralPath $InstallerPath)) { throw "No existe el instalador: $InstallerPath" }
        $installer = (Resolve-Path -LiteralPath $InstallerPath).Path
    } else {
        $installer = Join-Path ([IO.Path]::GetTempPath()) "rustdesk-$Version-x86_64.exe"
        $url = "https://github.com/rustdesk/rustdesk/releases/download/$Version/rustdesk-$Version-x86_64.exe"
        Write-Step "Descargando RustDesk $Version oficial"
        Invoke-WebRequest -Uri $url -OutFile $installer -UseBasicParsing
        $downloaded = $true
    }
    if (-not $ExpectedSha256 -and -not $InstallerPath -and $OfficialSha256.ContainsKey($Version)) {
        $ExpectedSha256 = $OfficialSha256[$Version]
    }
    $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLower()
    Write-Step 'Verificando instalador'
    Write-Ok "SHA-256 $hash"
    if ($ExpectedSha256) {
        if ($hash -ne $ExpectedSha256.ToLower()) { throw "El SHA-256 NO coincide (esperado $ExpectedSha256). Se aborta." }
        Write-Ok 'La huella coincide con la esperada'
    } else {
        Write-Warn2 'Sin SHA-256 de referencia: comprueba la huella a mano.'
    }
    $sig = Get-AuthenticodeSignature -LiteralPath $installer
    $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '(sin firma)' }
    if ($sig.Status -eq 'Valid') { Write-Ok "Firma válida: $signer" }
    elseif ($AllowUnsigned) { Write-Warn2 "Firma: $($sig.Status) ($signer). Continuando por -AllowUnsigned." }
    else { throw "El instalador no tiene firma válida (estado: $($sig.Status)). Usa -AllowUnsigned solo si es tu propia compilación." }

    # 3) instalación -----------------------------------------------------------------------------
    $rd = Join-Path $env:ProgramFiles 'RustDesk\RustDesk.exe'
    Write-Step 'Instalando en silencio'
    # OJO: Start-Process -Wait esperaría también a los procesos hijos (la app y la bandeja de RustDesk
    # siguen corriendo tras instalar) y se quedaría colgado para siempre; se espera solo a este proceso.
    $p = Start-Process -FilePath $installer -ArgumentList '--silent-install' -PassThru
    $null = $p.Handle   # PowerShell 5.1: sin esto ExitCode puede quedar vacío tras WaitForExit
    if ($p.WaitForExit(180000)) { Write-Ok "instalador terminó (código $($p.ExitCode))" }
    else { Write-Warn2 'El instalador sigue en ejecución tras 3 min; se continúa comprobando archivos y servicio.' }
    $deadline = (Get-Date).AddSeconds(120)
    while (-not (Test-Path -LiteralPath $rd) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 3 }
    if (-not (Test-Path -LiteralPath $rd)) { throw "No aparece $rd tras la instalación." }
    $svc = $null
    while ((Get-Date) -lt $deadline) {
        $svc = Get-Service -Name 'RustDesk' -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { break }
        if ($svc -and $svc.Status -ne 'Running') { try { Start-Service -Name 'RustDesk' } catch { } }
        Start-Sleep -Seconds 3
    }
    if (-not $svc -or (Get-Service -Name 'RustDesk').Status -ne 'Running') { throw 'El servicio de RustDesk no está en ejecución.' }
    Write-Ok 'servicio RustDesk en ejecución'
    Start-Sleep -Seconds 5

    # 4) configuración ---------------------------------------------------------------------------
    Write-Step 'Configurando servidor'
    Set-RdOption $rd 'custom-rendezvous-server' $Server
    Set-RdOption $rd 'key' $Key $true
    if ($Api) { Set-RdOption $rd 'api-server' $Api }
    if (-not $KeepUpdateCheck) { Set-RdOption $rd 'enable-check-update' 'N' }
    Write-Ok "servidor=$Server api=$(if ($Api) { $Api } else { '(ninguna)' })"

    # acceso desatendido: entra solo quien tenga la contraseña permanente (src: password_security.rs)
    Write-Step 'Configurando acceso desatendido'
    Set-RdOption $rd 'approve-mode' 'password'                         # sin botón "Aceptar"
    Set-RdOption $rd 'verification-method' 'use-permanent-password'    # sin contraseña temporal
    Set-RdOption $rd 'direct-server' 'N' $false @('')                  # sin acceso directo por IP
    Write-Ok 'solo contraseña permanente, sin clic, sin IP directa'

    # 5) contraseña permanente e ID --------------------------------------------------------------
    Write-Step 'Fijando contraseña permanente'
    $res = Invoke-Rd $rd @('--password', $Password) $false
    if ($res -notmatch 'Done') {
        Write-Warn2 "Respuesta inesperada de --password: '$res'"
        Write-Warn2 'Comprueba la contraseña conectándote a este equipo antes de irte.'
    } else { Write-Ok 'contraseña establecida' }

    $id = ''
    for ($i = 1; $i -le 12 -and $id -notmatch '^\d{6,12}$'; $i++) {
        $id = (Invoke-Rd $rd @('--get-id')).Trim()
        if ($id -notmatch '^\d{6,12}$') { Start-Sleep -Seconds 5 }
    }
    if ($id -notmatch '^\d{6,12}$') { throw "No se pudo leer el ID (respuesta: '$id')." }
    Write-Ok "ID: $id"

    # 5b) comprobación final: volver a leer la configuración DESPUÉS de todo lo demás ----------------
    Write-Step 'Verificando configuración final'
    $expected = [ordered]@{
        'custom-rendezvous-server' = $Server
        'key'                      = $Key
        'approve-mode'             = 'password'
        'verification-method'      = 'use-permanent-password'
    }
    if ($Api) { $expected['api-server'] = $Api }
    $bad = @()
    for ($round = 1; $round -le 2; $round++) {
        $bad = @()
        foreach ($name in $expected.Keys) {
            if ((Invoke-Rd $rd @('--option', $name)) -cne $expected[$name]) { $bad += $name }
        }
        # acceso directo por IP: solo se activa con 'Y'
        if ((Invoke-Rd $rd @('--option', 'direct-server')) -eq 'Y') { $bad += 'direct-server' }
        if (-not $bad) { break }
        Write-Warn2 "Falta o difiere: $($bad -join ', '). Reaplicando (intento $round)..."
        foreach ($name in $bad) {
            if ($name -eq 'direct-server') { Set-RdOption $rd 'direct-server' 'N' $false @('') }
            else { Set-RdOption $rd $name $expected[$name] ($name -eq 'key') }
        }
        Start-Sleep -Seconds 5
    }
    if ($bad) { throw "La configuración no quedó guardada: $($bad -join ', '). Revisa antes de dejar el equipo." }
    Write-Ok 'servidor, llave, API y acceso desatendido confirmados en el servicio'

    # 6) archivo de resultado protegido ----------------------------------------------------------
    $outFile = Join-Path $OutDir ("rustdesk-{0}.txt" -f $env:COMPUTERNAME)
    $lines = @(
        "equipo:     $env:COMPUTERNAME",
        "fecha:      $((Get-Date).ToString('yyyy-MM-dd HH:mm'))",
        "version:    $Version",
        "servidor:   $Server",
        "api:        $Api",
        "ID:         $id"
    )
    # la contraseña solo va al archivo si fue aleatoria (si la escribiste tú, ya la tienes)
    if ($generated) { $lines += "contrasena: $Password" }
    $lines | Set-Content -LiteralPath $outFile -Encoding UTF8
    & icacls.exe $outFile /inheritance:r /grant:r '*S-1-5-32-544:(F)' '*S-1-5-18:(F)' | Out-Null
    Write-Step 'Listo'
    Write-Host ''
    Write-Host "    ID DE ESTE EQUIPO:  $id" -ForegroundColor Green
    Write-Host ''
    Write-Host "    Datos guardados en: $outFile (solo Administradores/SYSTEM)." -ForegroundColor Green
    if ($generated) {
        Write-Host '    La contraseña se generó aleatoriamente y está en ese archivo; no se muestra en pantalla.'
        Write-Host '    Cópiala a tu gestor de contraseñas y borra el archivo.' -ForegroundColor Green
    } else {
        Write-Host '    Anota el ID en tu gestor junto a la contraseña. Prueba conectarte antes de irte.' -ForegroundColor Green
    }
    $code = 0
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    $code = 1
}
finally {
    if ($downloaded -and (Test-Path -LiteralPath $installer)) { Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue }
    $Password = $null   # no dejar la contraseña en la sesión
}
if ($Elevated) { Read-Host 'Pulsa Enter para cerrar' | Out-Null }
exit $code
