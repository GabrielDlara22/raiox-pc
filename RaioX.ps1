#Requires -Version 5.1
<#
.SYNOPSIS
    Raio-X do PC: inventário detalhado de hardware e diagnóstico de saúde de um computador Windows.

.DESCRIPTION
    Coleta processador (núcleos, clocks, caches, instruções), memória (cada pente em cada slot),
    placa-mãe e BIOS, vídeo e monitores, discos (saúde, temperatura, desgaste), rede, bateria,
    sistema e programas instalados. Avalia a saúde do PC, dá uma nota de 0 a 100 e gera um
    painel HTML interativo com gráficos.

.PARAMETER Saida
    Pasta onde o relatório será salvo. Padrão: .\relatorios

.PARAMETER SemAbrir
    Não abre o relatório no navegador ao terminar.

.PARAMETER DiasEventos
    Quantos dias de erros do Visualizador de Eventos analisar. Padrão: 7

.PARAMETER AoVivo
    Depois de gerar o relatório, abre um servidor local (só neste PC) e o painel ganha a aba
    Sensores, que atualiza a cada 2 segundos com uso, clocks, temperaturas, GPU, disco, rede e bateria.

.PARAMETER Porta
    Porta local do modo ao vivo. Padrão: 8765

.EXAMPLE
    .\RaioX.ps1

.EXAMPLE
    .\RaioX.ps1 -AoVivo

.EXAMPLE
    .\RaioX.ps1 -Saida C:\Relatorios -DiasEventos 3 -SemAbrir
#>
[CmdletBinding()]
param(
    [string]$Saida = (Join-Path $PSScriptRoot 'relatorios'),
    [switch]$SemAbrir,
    [ValidateRange(1, 60)]
    [int]$DiasEventos = 7,
    [switch]$AoVivo,
    [ValidateRange(1024, 65535)]
    [int]$Porta = 8765
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'
$versao  = '3.1.0'
$inicio  = Get-Date
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
               [Security.Principal.WindowsBuiltInRole]::Administrator)

$template = Join-Path $PSScriptRoot 'template.html'
if (-not (Test-Path $template)) {
    Write-Host "  template.html não encontrado ao lado do script." -ForegroundColor Red
    exit 1
}

# =================================================================== utilidades
$checks = [System.Collections.Generic.List[object]]::new()

function Add-Check {
    param(
        [Parameter(Mandatory)][string]$Secao,
        [Parameter(Mandatory)][string]$Item,
        [string]$Valor = '-',
        [ValidateSet('ok', 'aviso', 'critico', 'info')][string]$Status = 'info',
        [string]$Dica = ''
    )
    $checks.Add([pscustomobject]@{ Secao = $Secao; Item = $Item; Valor = $Valor; Status = $Status; Dica = $Dica })
}

function Write-Etapa([string]$Texto) { Write-Host "  > $Texto" -ForegroundColor Cyan }

function Format-Bytes([double]$Bytes) {
    if ($Bytes -ge 1TB) { return '{0:N1} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    return '{0:N0} MB' -f ($Bytes / 1MB)
}

function Format-Data([object]$Data, [string]$Formato = 'dd/MM/yyyy') {
    if ($Data -is [datetime] -and $Data.Year -gt 1601) { return $Data.ToString($Formato) }
    $d = [datetime]::MinValue
    if ($Data -and [datetime]::TryParse([string]$Data, [ref]$d)) { return $d.ToString($Formato) }
    return $null
}

function Get-Texto([object]$Valor) { if ($null -eq $Valor) { return $null }; $t = ([string]$Valor).Trim(); if ($t) { $t } else { $null } }

# Lê "Chave : Valor" da saída do netsh; $Padrao é uma regex que aceita rótulos em português ou inglês.
function Get-NetshValor([string[]]$Linhas, [string]$Padrao) {
    foreach ($l in $Linhas) {
        if ($l -match '^\s*([^:]+?)\s*:\s*(.*)$') {
            $k = $Matches[1].Trim(); $v = $Matches[2].Trim()
            if ($k -match "^(?:$Padrao)$") { return $v }
        }
    }
}

function Get-Faixa([double]$Valor, [double]$Aviso, [double]$Critico, [switch]$MenorPior) {
    if ($MenorPior) {
        if ($Valor -le $Critico) { return 'critico' }
        if ($Valor -le $Aviso)   { return 'aviso' }
        return 'ok'
    }
    if ($Valor -ge $Critico) { return 'critico' }
    if ($Valor -ge $Aviso)   { return 'aviso' }
    return 'ok'
}

function ConvertFrom-WmiTexto([object]$Codigos) {
    if (-not $Codigos) { return $null }
    Get-Texto (-join ($Codigos | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ }))
}

Write-Host ''
Write-Host "  RAIO-X DO PC v$versao" -ForegroundColor Yellow
Write-Host "  $env:COMPUTERNAME  |  $(if ($isAdmin) { 'administrador' } else { 'usuário comum (temperatura de disco, BitLocker e TPM ficam de fora)' })" -ForegroundColor DarkGray
Write-Host ''

# =================================================================== sistema operacional
Write-Etapa 'Sistema operacional'
$os  = Get-CimInstance Win32_OperatingSystem
$cs  = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$up  = (Get-Date) - $os.LastBootUpTime

$sistema = [ordered]@{
    nome         = $os.Caption
    versao       = $cv.DisplayVersion
    build        = "$($os.BuildNumber).$($cv.UBR)"
    arquitetura  = $os.OSArchitecture
    instalado    = Format-Data $os.InstallDate
    ultimoBoot   = Format-Data $os.LastBootUpTime 'dd/MM/yyyy HH:mm'
    ligadoHa     = '{0}d {1}h {2}min' -f $up.Days, $up.Hours, $up.Minutes
    rede         = if ($cs.PartOfDomain) { "Domínio $($cs.Domain)" } else { "Grupo de trabalho $($cs.Workgroup)" }
    idioma       = (Get-Culture).DisplayName
    fusoHorario  = (Get-TimeZone).DisplayName
    inicializacao = @(Get-CimInstance Win32_StartupCommand | Select-Object -ExpandProperty Name -Unique | Sort-Object)
}

Add-Check 'Sistema' 'Ligado há' $sistema.ligadoHa (Get-Faixa $up.TotalDays 7 14) 'Reiniciar aplica atualizações pendentes e libera memória.'
Add-Check 'Sistema' 'Programas na inicialização' ("{0} programas abrem com o Windows" -f $sistema.inicializacao.Count) `
    (Get-Faixa $sistema.inicializacao.Count 12 20) 'Muitos programas na inicialização deixam o boot lento. Desative os desnecessários no Gerenciador de Tarefas.'

# =================================================================== placa-mãe e firmware
Write-Etapa 'Placa-mãe e BIOS'
$bb  = Get-CimInstance Win32_BaseBoard
$fw  = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control').PEFirmwareType
$sb  = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled
$tpm = Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm

$placa = [ordered]@{
    fabricante  = Get-Texto $cs.Manufacturer
    modelo      = Get-Texto $cs.Model
    sku         = Get-Texto $cs.SystemSKUNumber
    serie       = Get-Texto $bios.SerialNumber
    placaFabricante = Get-Texto $bb.Manufacturer
    placaModelo = Get-Texto $bb.Product
    placaVersao = Get-Texto $bb.Version
    placaSerie  = Get-Texto $bb.SerialNumber
    biosFabricante = Get-Texto $bios.Manufacturer
    biosVersao  = Get-Texto $bios.SMBIOSBIOSVersion
    biosData    = Format-Data $bios.ReleaseDate
    smbios      = "$($bios.SMBIOSMajorVersion).$($bios.SMBIOSMinorVersion)"
    firmware    = switch ($fw) { 2 { 'UEFI' } 1 { 'BIOS legado' } default { $null } }
    secureBoot  = if ($null -eq $sb) { $null } elseif ($sb -eq 1) { 'Ativado' } else { 'Desativado' }
    tpm         = if ($tpm) { "Versão $(($tpm.SpecVersion -split ',')[0].Trim())" } elseif ($isAdmin) { 'Não encontrado' } else { $null }
    audio       = @(Get-CimInstance Win32_SoundDevice | Select-Object -ExpandProperty Name -Unique)
}

# =================================================================== processador
Write-Etapa 'Processador'
$cpus = @(Get-CimInstance Win32_Processor)
$p    = $cpus[0]
$cacheL1 = (Get-CimInstance Win32_CacheMemory | Where-Object Level -eq 3 | Measure-Object InstalledSize -Sum).Sum

# Duas leituras dos contadores brutos com 1 s de intervalo: uso = 1 - (tempo ocioso / tempo decorrido)
$leitura1 = @{}; Get-CimInstance Win32_PerfRawData_PerfOS_Processor | ForEach-Object { $leitura1[$_.Name] = $_ }
Start-Sleep -Milliseconds 1000
$usos = @{}
foreach ($r in Get-CimInstance Win32_PerfRawData_PerfOS_Processor) {
    $a = $leitura1[$r.Name]; if (-not $a) { continue }
    $dt = [double]$r.Timestamp_Sys100NS - $a.Timestamp_Sys100NS
    if ($dt -le 0) { continue }
    $usos[$r.Name] = [int][math]::Max(0, [math]::Min(100, 100 * (1 - ([double]$r.PercentProcessorTime - $a.PercentProcessorTime) / $dt)))
}
$usoCpu     = [int]$usos['_Total']
$usoNucleos = @($usos.Keys | Where-Object { $_ -ne '_Total' } | Sort-Object { [int]$_ } | ForEach-Object { $usos[$_] })
$pinfo    = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation | Where-Object Name -eq '_Total'
$clockAtual = if ($pinfo.PercentProcessorPerformance) { [int]($p.MaxClockSpeed * $pinfo.PercentProcessorPerformance / 100) } else { $p.CurrentClockSpeed }

if (-not ('RaioX.Cpu' -as [type])) {
    Add-Type -Namespace RaioX -Name Cpu -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint feature);'
}
$recursos = [ordered]@{
    'MMX' = 3; 'SSE' = 6; 'SSE2' = 10; 'SSE3' = 13; 'SSSE3' = 36; 'SSE4.1' = 37; 'SSE4.2' = 38
    'AVX' = 39; 'AVX2' = 40; 'AVX-512' = 41; 'RDRAND' = 28; 'NX' = 12; 'SLAT' = 20; 'VT-x / AMD-V' = 21
}
$instrucoes = @(foreach ($r in $recursos.GetEnumerator()) {
    [ordered]@{ nome = $r.Key; ok = [bool][RaioX.Cpu]::IsProcessorFeaturePresent($r.Value) }
})

$cpu = [ordered]@{
    nome        = Get-Texto $p.Name
    fabricante  = Get-Texto $p.Manufacturer
    familia     = Get-Texto $p.Caption
    arquitetura = switch ($p.Architecture) { 0 { 'x86' } 9 { 'x64' } 12 { 'ARM64' } default { "Código $($p.Architecture)" } }
    soquete     = Get-Texto $p.SocketDesignation
    processadores = $cpus.Count
    nucleos     = ($cpus | Measure-Object NumberOfCores -Sum).Sum
    threads     = ($cpus | Measure-Object NumberOfLogicalProcessors -Sum).Sum
    clockBase   = $p.MaxClockSpeed
    clockAtual  = $clockAtual
    l1          = $cacheL1
    l2          = $p.L2CacheSize
    l3          = $p.L3CacheSize
    virtualizacao = if ($p.VirtualizationFirmwareEnabled -or [RaioX.Cpu]::IsProcessorFeaturePresent(21)) { 'Ativada' } else { 'Desativada ou em uso pelo Hyper-V' }
    id          = Get-Texto $p.ProcessorId
    uso         = $usoCpu
    usoNucleos  = $usoNucleos
    instrucoes  = $instrucoes
}
Add-Check 'Desempenho' 'Uso do processador' "$usoCpu%" (Get-Faixa $usoCpu 80 95) 'Veja no Gerenciador de Tarefas qual programa está consumindo.'

# =================================================================== memória
Write-Etapa 'Memória'
$mods   = @(Get-CimInstance Win32_PhysicalMemory)
$matriz = Get-CimInstance Win32_PhysicalMemoryArray | Where-Object Use -eq 3 | Select-Object -First 1
$pm     = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
$tiposRam = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }

function Get-FabricanteRam([string]$Codigo) {
    switch -Regex ($Codigo) {
        '80CE|^CE00|Samsung'   { return 'Samsung' }
        '80AD|^AD00|Hynix'     { return 'SK hynix' }
        '802C|^2C00|Micron'    { return 'Micron' }
        '859B|Crucial'         { return 'Crucial' }
        '0198|^9801|Kingston'  { return 'Kingston' }
        '04CB|ADATA'           { return 'ADATA' }
        '04F1|Corsair'         { return 'Corsair' }
        default                { return (Get-Texto $Codigo) }
    }
}

$modulos = @(foreach ($m in $mods) {
    [ordered]@{
        slot       = Get-Texto $m.DeviceLocator
        banco      = Get-Texto $m.BankLabel
        capacidade = [int64]$m.Capacity
        tipo       = if ($tiposRam.ContainsKey([int]$m.SMBIOSMemoryType)) { $tiposRam[[int]$m.SMBIOSMemoryType] } else { $null }
        velocidade = $m.Speed
        velocidadeAtual = $m.ConfiguredClockSpeed
        fabricante = Get-FabricanteRam $m.Manufacturer
        partNumber = Get-Texto $m.PartNumber
        serie      = Get-Texto $m.SerialNumber
        formato    = switch ([int]$m.FormFactor) { 8 { 'DIMM' } 12 { 'SO-DIMM' } 13 { 'Soldada' } default { $null } }
        tensao     = if ($m.ConfiguredVoltage) { '{0:N2} V' -f ($m.ConfiguredVoltage / 1000) } else { $null }
    }
})

$ramTotal = [int64]$os.TotalVisibleMemorySize * 1KB
$ramDisp  = [int64]$pm.AvailableBytes
$ramUso   = [math]::Round((1 - $ramDisp / $ramTotal) * 100)
$processos = @(Get-Process | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ nome = $_.Name; bytes = [int64]($_.Group | Measure-Object WorkingSet64 -Sum).Sum; qtd = $_.Count }
    } | Sort-Object bytes -Descending | Select-Object -First 10)

$memoria = [ordered]@{
    instalada    = [int64]($mods | Measure-Object Capacity -Sum).Sum
    utilizavel   = $ramTotal
    disponivel   = $ramDisp
    emUso        = $ramTotal - $ramDisp
    usoPct       = $ramUso
    cache        = [int64]$pm.CacheBytes
    commit       = [int64]$pm.CommittedBytes
    commitLimite = [int64]$pm.CommitLimit
    tipo         = ($modulos | Where-Object tipo | Select-Object -First 1).tipo
    velocidade   = ($mods | Measure-Object Speed -Maximum).Maximum
    slotsTotal   = if ($matriz.MemoryDevices) { $matriz.MemoryDevices } else { $mods.Count }
    slotsUsados  = $mods.Count
    maximo       = if ($matriz.MaxCapacityEx) { [int64]$matriz.MaxCapacityEx * 1KB } elseif ($matriz.MaxCapacity) { [int64]$matriz.MaxCapacity * 1KB } else { $null }
    modulos      = $modulos
    processos    = $processos
}
Add-Check 'Desempenho' 'Memória RAM' ("{0} em uso de {1} ({2}%)" -f (Format-Bytes $memoria.emUso), (Format-Bytes $ramTotal), $ramUso) `
    (Get-Faixa $ramUso 85 95) 'Feche programas pesados ou avalie aumentar a memória.'
if ($ramTotal -lt 7.5GB) {
    Add-Check 'Desempenho' 'Quantidade de RAM' (Format-Bytes $ramTotal) 'aviso' 'Para Windows 11 com Office e navegador, 8 GB é o mínimo confortável.'
}

# =================================================================== vídeo e monitores
Write-Etapa 'Vídeo e monitores'
$classeVideo = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$regVideo = @(Get-ChildItem $classeVideo | Where-Object PSChildName -match '^\d{4}$' | ForEach-Object { Get-ItemProperty $_.PSPath })

$gpus = @(foreach ($g in Get-CimInstance Win32_VideoController) {
    $reg  = $regVideo | Where-Object DriverDesc -eq $g.Name | Select-Object -First 1
    $vram = $null
    if ($reg.'HardwareInformation.qwMemorySize') { $vram = [int64]$reg.'HardwareInformation.qwMemorySize' }
    elseif ($reg.'HardwareInformation.MemorySize') {
        $v = $reg.'HardwareInformation.MemorySize'
        $vram = if ($v -is [byte[]]) { [int64][BitConverter]::ToUInt32($v, 0) } else { [int64]$v }
    }
    elseif ($g.AdapterRAM) { $vram = [int64]$g.AdapterRAM }
    [ordered]@{
        nome       = Get-Texto $g.Name
        fabricante = Get-Texto $g.AdapterCompatibility
        vram       = $vram
        driver     = Get-Texto $g.DriverVersion
        dataDriver = Format-Data $g.DriverDate
        resolucao  = if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution) x $($g.CurrentVerticalResolution)" } else { $null }
        taxa       = if ($g.CurrentRefreshRate) { "$($g.CurrentRefreshRate) Hz" } else { $null }
        cores      = if ($g.CurrentBitsPerPixel) { "$($g.CurrentBitsPerPixel) bits" } else { $null }
    }
})

$paramsTela = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBasicDisplayParams)
$monitores  = @(foreach ($m in Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID) {
    $pp = $paramsTela | Where-Object InstanceName -eq $m.InstanceName | Select-Object -First 1
    $pol = if ($pp.MaxHorizontalImageSize -and $pp.MaxVerticalImageSize) {
        [math]::Round([math]::Sqrt([math]::Pow($pp.MaxHorizontalImageSize, 2) + [math]::Pow($pp.MaxVerticalImageSize, 2)) / 2.54, 1)
    }
    $nome = ConvertFrom-WmiTexto $m.UserFriendlyName
    [ordered]@{
        nome       = if ($nome) { $nome } else { 'Tela integrada' }
        fabricante = ConvertFrom-WmiTexto $m.ManufacturerName
        codigo     = ConvertFrom-WmiTexto $m.ProductCodeID
        serie      = ConvertFrom-WmiTexto $m.SerialNumberID
        ano        = if ($m.YearOfManufacture) { [string]$m.YearOfManufacture } else { $null }
        polegadas  = $pol
        ativo      = [bool]$m.Active
    }
})

# =================================================================== armazenamento
Write-Etapa 'Armazenamento'
$discos = @(foreach ($d in Get-PhysicalDisk | Sort-Object DeviceId) {
    $rc = if ($isAdmin) { $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue } else { $null }   # exige administrador
    [ordered]@{
        nome        = Get-Texto $d.FriendlyName
        tipo        = Get-Texto ([string]$d.MediaType)
        barramento  = Get-Texto ([string]$d.BusType)
        tamanho     = [int64]$d.Size
        saude       = Get-Texto ([string]$d.HealthStatus)
        firmware    = Get-Texto $d.FirmwareVersion
        serie       = Get-Texto $d.SerialNumber
        temperatura = if ($rc.Temperature) { [int]$rc.Temperature } else { $null }
        desgaste    = if ($null -ne $rc.Wear) { [int]$rc.Wear } else { $null }
        horasLigado = if ($rc.PowerOnHours) { [int64]$rc.PowerOnHours } else { $null }
        errosLeitura = if ($null -ne $rc.ReadErrorsTotal) { [int64]$rc.ReadErrorsTotal } else { $null }
    }
    $st = switch ([string]$d.HealthStatus) { 'Healthy' { 'ok' } 'Warning' { 'aviso' } 'Unhealthy' { 'critico' } default { 'info' } }
    $pt = switch ([string]$d.HealthStatus) { 'Healthy' { 'saudável' } 'Warning' { 'atenção' } 'Unhealthy' { 'com defeito' } default { [string]$d.HealthStatus } }
    Add-Check 'Discos' "Saúde: $($d.FriendlyName)" $pt $st 'Disco com alerta de saúde: faça backup agora e programe a troca.'
    if ($rc.Temperature -ge 60) {
        Add-Check 'Discos' "Temperatura: $($d.FriendlyName)" "$($rc.Temperature) °C" (Get-Faixa $rc.Temperature 60 70) 'Disco quente: verifique a ventilação do equipamento.'
    }
})

$volumes = @(foreach ($v in Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size } | Sort-Object DriveLetter) {
    $pct = [math]::Round($v.SizeRemaining / $v.Size * 100)
    Add-Check 'Discos' "Espaço em $($v.DriveLetter):" ("{0} livres de {1} ({2}%)" -f (Format-Bytes $v.SizeRemaining), (Format-Bytes $v.Size), $pct) `
        (Get-Faixa $pct 15 8 -MenorPior) 'Libere espaço: Limpeza de Disco, Lixeira, Downloads e arquivos temporários.'
    [ordered]@{
        letra   = "$($v.DriveLetter):"
        rotulo  = Get-Texto $v.FileSystemLabel
        sistema = Get-Texto $v.FileSystem
        tamanho = [int64]$v.Size
        livre   = [int64]$v.SizeRemaining
    }
})

# =================================================================== rede e wi-fi
Write-Etapa 'Rede e Wi-Fi'
$adaptadores = @(foreach ($a in Get-NetAdapter -Physical | Sort-Object Status -Descending) {
    # Placas sem pilha IP (comum em máquinas virtuais) fazem o Get-NetIPConfiguration lançar erro
    $cfg = try { Get-NetIPConfiguration -InterfaceIndex $a.ifIndex -ErrorAction Stop } catch { $null }
    [ordered]@{
        nome       = $a.Name
        descricao  = Get-Texto $a.InterfaceDescription
        status     = [string]$a.Status
        mac        = Get-Texto $a.MacAddress
        velocidade = Get-Texto $a.LinkSpeed
        ipv4       = Get-Texto (($cfg.IPv4Address.IPAddress) -join ', ')
        gateway    = Get-Texto (($cfg.IPv4DefaultGateway.NextHop) -join ', ')
        dns        = Get-Texto ((($cfg.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses) -join ', ')
        driver     = Get-Texto $a.DriverVersion
        dataDriver = Format-Data $a.DriverDate
        fornecedor = Get-Texto $a.DriverProvider
        wifi       = ($a.PhysicalMediaType -match '802\.11' -or $a.InterfaceDescription -match 'Wi-?Fi|Wireless|WLAN')
    }
    if ($a.Status -eq 'Up') {
        $ip = ($cfg.IPv4Address | Select-Object -First 1).IPAddress
        if ($ip -like '169.254.*') {
            Add-Check 'Rede' "IP de $($a.Name)" $ip 'critico' 'IP 169.254.x.x significa que o PC não recebeu endereço do DHCP.'
        }
    }
})
if (-not ($adaptadores | Where-Object status -eq 'Up')) {
    Add-Check 'Rede' 'Conexão' 'Nenhuma placa de rede conectada' 'critico' 'Verifique o cabo, o Wi-Fi ou se a placa está desativada.'
}

$gw = (Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
        Select-Object -First 1).IPv4DefaultGateway.NextHop
if ($gw) {
    $okGw = Test-Connection $gw -Count 2 -Quiet
    Add-Check 'Rede' 'Gateway (roteador)' ("{0} {1}" -f $gw, $(if ($okGw) { 'respondendo' } else { 'sem resposta' })) `
        $(if ($okGw) { 'ok' } else { 'aviso' }) 'Alguns roteadores bloqueiam ping; se a internet funciona, pode ignorar.'
} else {
    Add-Check 'Rede' 'Gateway (roteador)' 'Nenhum gateway configurado' 'critico' 'Sem gateway o PC não sai para a internet.'
}

$dnsOk = [bool](Resolve-DnsName 'www.microsoft.com' -DnsOnly -QuickTimeout)
Add-Check 'Rede' 'DNS' $(if ($dnsOk) { 'Resolvendo nomes normalmente' } else { 'Falha ao resolver nomes' }) `
    $(if ($dnsOk) { 'ok' } else { 'critico' }) 'Tente ipconfig /flushdns e confira os servidores DNS da placa.'

$net = $false
try {
    Add-Type -AssemblyName System.Net.Http
    $http = [System.Net.Http.HttpClient]::new()
    $http.Timeout = [TimeSpan]::FromSeconds(6)
    $net = ($http.GetStringAsync('http://www.msftconnecttest.com/connecttest.txt').GetAwaiter().GetResult()) -like 'Microsoft Connect Test*'
    $http.Dispose()
} catch { $net = $false }
Add-Check 'Rede' 'Internet' $(if ($net) { 'Acesso OK' } else { 'Sem acesso à internet' }) `
    $(if ($net) { 'ok' } else { 'critico' }) 'Pode ser rede, proxy ou firewall bloqueando a saída.'

$wifi = $null
$placaWifi = $adaptadores | Where-Object wifi | Select-Object -First 1
if ($placaWifi) {
    $dataDrv = [datetime]::MinValue
    if ([datetime]::TryParseExact([string]$placaWifi.dataDriver, 'dd/MM/yyyy', $null, 'None', [ref]$dataDrv)) {
        $idade = ((Get-Date) - $dataDrv).TotalDays / 365
        Add-Check 'Wi-Fi' 'Driver do Wi-Fi' ("{0} ({1})" -f $placaWifi.driver, $placaWifi.dataDriver) (Get-Faixa $idade 2 4) `
            'Driver antigo é a causa nº 1 de Wi-Fi caindo. Baixe a versão nova no site do fabricante do notebook.'
    }

    $wl = netsh wlan show interfaces 2>$null
    $wifi = [ordered]@{
        estado  = Get-NetshValor $wl 'State|Estado'
        ssid    = Get-NetshValor $wl 'SSID'
        sinal   = Get-NetshValor $wl 'Signal|Sinal'
        radio   = Get-NetshValor $wl 'Radio type|Tipo de r.dio'
        banda   = Get-NetshValor $wl 'Band|Banda'
        canal   = Get-NetshValor $wl 'Channel|Canal'
        autenticacao = Get-NetshValor $wl 'Authentication|Autentica.+'
        taxa    = Get-NetshValor $wl 'Receive rate \(Mbps\)|Taxa de recep.+'
    }
    # Redes ao redor (analisador de canais). O Windows 11 pode exigir permissão de localização.
    $redesTxt = netsh wlan show networks mode=bssid 2>$null
    $proximas = [System.Collections.Generic.List[object]]::new()
    $ssidAtual = $null; $ap = $null; $autAtual = $null
    foreach ($l in $redesTxt) {
        if ($l -match '^SSID \d+\s*:\s*(.*)$') {
            $ssidAtual = $Matches[1].Trim(); if (-not $ssidAtual) { $ssidAtual = '(rede oculta)' }
            $ap = $null; $autAtual = $null; continue
        }
        if ($l -match '^\s*BSSID \d+\s*:\s*(.+)$') {
            $ap = [ordered]@{ ssid = $ssidAtual; bssid = $Matches[1].Trim(); sinal = $null; canal = $null; banda = $null; radio = $null; autenticacao = $autAtual }
            $proximas.Add($ap); continue
        }
        if ($l -match '^\s*([^:]+?)\s*:\s*(.*)$') {
            $k = $Matches[1].Trim(); $v = $Matches[2].Trim()
            if (-not $ap -and $k -match '^(Authentication|Autentica.+)$') { $autAtual = $v }
            if ($ap) {
                switch -Regex ($k) {
                    '^(Signal|Sinal)$'                 { $ap.sinal = [int]($v -replace '\D', '') }
                    '^(Channel|Canal)$'                { $ap.canal = [int]($v -replace '\D', '') }
                    '^(Band|Banda)$'                   { $ap.banda = $v }
                    '^(Radio type|Tipo de r.dio)$'     { $ap.radio = $v }
                }
            }
        }
    }
    foreach ($ap in $proximas) { if (-not $ap.banda -and $ap.canal) { $ap.banda = if ($ap.canal -le 14) { '2,4 GHz' } else { '5 GHz' } } }
    $wifi.proximas = @($proximas)
    if (-not $proximas.Count) { $wifi.proximasErro = Get-Texto (($redesTxt | Where-Object { $_ -match '\S' } | Select-Object -First 2) -join ' ') }

    if ($wifi.ssid) {
        $sinalNum = [int]($wifi.sinal -replace '\D', '')
        Add-Check 'Wi-Fi' 'Sinal do Wi-Fi' ("{0} em {1}" -f $wifi.sinal, $wifi.ssid) (Get-Faixa $sinalNum 50 30 -MenorPior) `
            'Sinal fraco: aproxime-se do roteador ou avalie um access point mais perto.'
    }

    # Economia de energia do adaptador sem fio no plano atual (0 = desempenho máximo)
    $pc  = powercfg /q SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 2>$null
    $idx = @([regex]::Matches(($pc -join "`n"), ':\s*0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if ($idx.Count -ge 2) {
        $nomes = @('desempenho máximo', 'economia baixa', 'economia média', 'economia máxima')
        $ac = $idx[$idx.Count - 2]; $dc = $idx[$idx.Count - 1]
        $wifi.energia = "Tomada: $($nomes[$ac]) | Bateria: $($nomes[$dc])"
        Add-Check 'Wi-Fi' 'Economia de energia do Wi-Fi' $wifi.energia $(if ($ac -eq 0 -and $dc -eq 0) { 'ok' } else { 'aviso' }) `
            'Economia de energia na placa sem fio pode derrubar o Wi-Fi. Opções de energia > Adaptador sem fio > Desempenho máximo.'
    }
}

# =================================================================== bateria
Write-Etapa 'Bateria'
$bateria = $null
$bat = Get-CimInstance Win32_Battery | Select-Object -First 1
if ($bat) {
    # O relatório de bateria do powercfg funciona sem administrador
    $xmlTemp = Join-Path $env:TEMP "raiox-bateria-$PID.xml"
    powercfg /batteryreport /xml /output $xmlTemp *> $null
    $b1 = $null; $historicoBat = @()
    if (Test-Path $xmlTemp) {
        [xml]$br = Get-Content $xmlTemp -Raw
        Remove-Item $xmlTemp -Force -Confirm:$false
        $b1 = @($br.BatteryReport.Batteries.Battery)[0]
        # Capacidade ao longo do tempo (o Windows guarda um ponto por período de uso)
        $historicoBat = @($br.BatteryReport.History.HistoryEntry | Where-Object { $_.FullChargeCapacity -and $_.DesignCapacity } | ForEach-Object {
            [ordered]@{ data = Format-Data $_.EndDate; atual = [int64]$_.FullChargeCapacity; projetada = [int64]$_.DesignCapacity }
        } | Select-Object -Last 60)
    }
    $projetada = if ($b1.DesignCapacity) { [int64]$b1.DesignCapacity } else { $null }
    $atual     = if ($b1.FullChargeCapacity) { [int64]$b1.FullChargeCapacity } else { $null }
    $saude     = if ($projetada -and $atual) { [math]::Min(100, [math]::Round($atual / $projetada * 100)) } else { $null }
    $quimicas  = @{ 1 = 'Outra'; 2 = 'Desconhecida'; 3 = 'Chumbo-ácido'; 4 = 'NiCd'; 5 = 'NiMH'; 6 = 'Íon de lítio'; 7 = 'Zinco-ar'; 8 = 'Polímero de lítio' }
    $bateria = [ordered]@{
        nome       = Get-Texto $(if ($b1.Id) { $b1.Id } else { $bat.Name })
        fabricante = Get-Texto $b1.Manufacturer
        quimica    = if ($b1.Chemistry) { [string]$b1.Chemistry } else { $quimicas[[int]$bat.Chemistry] }
        carga      = [int]$bat.EstimatedChargeRemaining
        naTomada   = ($bat.BatteryStatus -in 2, 6, 7, 8, 9)
        restante   = if ($bat.EstimatedRunTime -and $bat.EstimatedRunTime -lt 71582788) { '{0}h {1:D2}min' -f [math]::Floor($bat.EstimatedRunTime / 60), ($bat.EstimatedRunTime % 60) } else { $null }
        projetada  = $projetada
        atual      = $atual
        saude      = $saude
        ciclos     = if ($b1.CycleCount) { [int]$b1.CycleCount } else { $null }
        historico  = $historicoBat
    }
    if ($null -ne $saude) {
        Add-Check 'Bateria' 'Saúde da bateria' ("{0}% da capacidade original" -f $saude) (Get-Faixa $saude 70 50 -MenorPior) `
            'Abaixo de 50% a bateria já não segura o dia; considere a troca.'
    }
}

# =================================================================== segurança
Write-Etapa 'Segurança'
$mp = Get-MpComputerStatus
$outrosAv = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct |
              Where-Object displayName -notmatch 'Windows Defender|Microsoft Defender' | Select-Object -ExpandProperty displayName -Unique)
if ($outrosAv) {
    # Outro antivírus instalado: o Defender fica em modo passivo, e isso é esperado.
    Add-Check 'Segurança' 'Antivírus' ($outrosAv -join ', ') 'ok'
} elseif ($mp) {
    Add-Check 'Segurança' 'Antivírus (Defender)' $(if ($mp.RealTimeProtectionEnabled) { 'Proteção em tempo real ativa' } else { 'Proteção em tempo real DESATIVADA' }) `
        $(if ($mp.RealTimeProtectionEnabled) { 'ok' } else { 'critico' }) 'Ative a proteção em tempo real em Segurança do Windows.'
    $idadeAssin = ((Get-Date) - $mp.AntivirusSignatureLastUpdated).TotalDays
    Add-Check 'Segurança' 'Assinaturas do antivírus' ("Atualizadas em {0:dd/MM/yyyy HH:mm}" -f $mp.AntivirusSignatureLastUpdated) `
        (Get-Faixa $idadeAssin 3 7) 'Assinaturas velhas não reconhecem ameaças novas.'
} else {
    Add-Check 'Segurança' 'Antivírus' 'Nenhum antivírus detectado' 'critico' 'Instale ou ative um antivírus.'
}

$fwDesligado = Get-NetFirewallProfile | Where-Object { -not $_.Enabled }
Add-Check 'Segurança' 'Firewall do Windows' $(if ($fwDesligado) { "Desligado em: $($fwDesligado.Name -join ', ')" } else { 'Ligado em todos os perfis' }) `
    $(if ($fwDesligado) { 'aviso' } else { 'ok' }) 'Firewall desligado deixa o PC exposto na rede.'

if ($placa.secureBoot) {
    Add-Check 'Segurança' 'Secure Boot' $placa.secureBoot $(if ($placa.secureBoot -eq 'Ativado') { 'ok' } else { 'aviso' }) `
        'Secure Boot impede que programas maliciosos carreguem antes do Windows. Ative na BIOS.'
}
if ($isAdmin) {
    $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive
    if ($bl) {
        $on = [string]$bl.ProtectionStatus -eq 'On'
        Add-Check 'Segurança' "BitLocker ($env:SystemDrive)" $(if ($on) { 'Disco criptografado' } else { 'Disco sem criptografia' }) `
            $(if ($on) { 'ok' } else { 'aviso' }) 'Em notebook, sem BitLocker qualquer pessoa lê o disco se o aparelho for roubado.'
    }
}

# =================================================================== auditoria de segurança (somente leitura)
Write-Etapa 'Auditoria de segurança'
$politica = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$uacOn = $politica.EnableLUA -ne 0
Add-Check 'Segurança' 'Controle de Conta de Usuário (UAC)' $(if ($uacOn) { 'Ativado' } else { 'DESATIVADO' }) $(if ($uacOn) { 'ok' } else { 'critico' }) `
    'Sem UAC, qualquer programa roda com poder total de administrador. Reative em Painel de Controle > Contas de Usuário.'

$smb1Reg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10'
$smb1On  = $smb1Reg -and $smb1Reg.Start -ne 4
Add-Check 'Segurança' 'Protocolo SMBv1' $(if ($smb1On) { 'Ativado' } else { 'Desativado' }) $(if ($smb1On) { 'critico' } else { 'ok' }) `
    'SMBv1 é o protocolo explorado pelo WannaCry. Desative em Recursos do Windows > Suporte para Compartilhamento de Arquivos SMB 1.0.'

$winlogon = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$autoLogon = [string]$winlogon.AutoAdminLogon -eq '1'
Add-Check 'Segurança' 'Login automático' $(if ($autoLogon) { "Ativado para $($winlogon.DefaultUserName)" } else { 'Desativado' }) $(if ($autoLogon) { 'aviso' } else { 'ok' }) `
    'Com login automático, qualquer pessoa que ligar o PC entra na conta, e a senha pode estar guardada no registro.'

$ts  = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
$rdpOn = $ts.fDenyTSConnections -eq 0
$nla = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').UserAuthentication -eq 1
Add-Check 'Segurança' 'Área de Trabalho Remota (RDP)' $(if (-not $rdpOn) { 'Desativada' } elseif ($nla) { 'Ativada, com autenticação de rede (NLA)' } else { 'Ativada SEM autenticação de rede' }) `
    $(if ($rdpOn -and -not $nla) { 'aviso' } elseif ($rdpOn) { 'info' } else { 'ok' }) 'RDP sem NLA aceita conexão antes de pedir a senha. Exija NLA nas propriedades do sistema.'

$convidado = Get-LocalUser | Where-Object { $_.SID -like '*-501' } | Select-Object -First 1
if ($convidado) {
    Add-Check 'Segurança' 'Conta Convidado' $(if ($convidado.Enabled) { 'ATIVA' } else { 'Desativada' }) $(if ($convidado.Enabled) { 'aviso' } else { 'ok' }) `
        'A conta Convidado permite entrar no PC sem senha. Desative em Gerenciamento do Computador > Usuários.'
}

$licenca = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" | Select-Object -First 1
if ($licenca) {
    $estados = @{ 0 = 'Sem licença'; 1 = 'Ativado'; 2 = 'Período de carência'; 3 = 'Carência adicional'; 4 = 'Não original'; 5 = 'Notificação'; 6 = 'Carência estendida' }
    Add-Check 'Segurança' 'Ativação do Windows' ("{0} ({1})" -f $estados[[int]$licenca.LicenseStatus], $licenca.Description) `
        $(if ($licenca.LicenseStatus -eq 1) { 'ok' } else { 'aviso' }) 'Windows não ativado mostra marca d''água e pode limitar recursos. Verifique a licença.'
}

# Administradores locais (via SID, funciona em qualquer idioma)
$grupoAdm = ((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value -split '\\')[-1]
$administradores = @(try {
    ([ADSI]"WinNT://$env:COMPUTERNAME/$grupoAdm,group").psbase.Invoke('Members') | ForEach-Object {
        $caminho = $_.GetType().InvokeMember('AdsPath', 'GetProperty', $null, $_, $null)
        $partes = ($caminho -replace '^WinNT://', '') -split '/'
        [ordered]@{
            nome   = if ($partes.Count -ge 3) { "$($partes[-2])\$($partes[-1])" } elseif ($partes.Count -eq 2) { "$($partes[0])\$($partes[1])" } else { $partes[-1] }
            tipo   = $_.GetType().InvokeMember('Class', 'GetProperty', $null, $_, $null)
            local  = $partes.Count -ge 3 -and $partes[-2] -eq $env:COMPUTERNAME
        }
    }
} catch { })
Add-Check 'Segurança' 'Administradores locais' ("{0}: {1}" -f $administradores.Count, (($administradores | ForEach-Object { $_.nome }) -join ', ')) `
    $(if ($administradores.Count -gt 4) { 'aviso' } else { 'info' }) 'Muitos administradores aumentam o risco. Usuário comum não deve ser administrador.'

# Portas abertas para a rede e quem abriu cada uma
$nomesProc = @{}; Get-Process | ForEach-Object { $nomesProc[[int]$_.Id] = $_.ProcessName }
$servicosConhecidos = @{
    21 = 'FTP'; 22 = 'SSH'; 23 = 'Telnet'; 80 = 'HTTP'; 135 = 'RPC do Windows'; 139 = 'NetBIOS'; 443 = 'HTTPS'; 445 = 'Compartilhamento de arquivos (SMB)'
    1433 = 'SQL Server'; 3306 = 'MySQL'; 3389 = 'Área de Trabalho Remota'; 5040 = 'Dispositivos conectados'; 5357 = 'Descoberta de rede (WSD)'
    5900 = 'VNC'; 5985 = 'WinRM (gerenciamento remoto)'; 5986 = 'WinRM (HTTPS)'; 7070 = 'AnyDesk'; 7680 = 'Otimização de Entrega do Windows Update'; 8080 = 'HTTP alternativo'
}
$portas = @(Get-NetTCPConnection -State Listen | Where-Object { $_.LocalAddress -notin '127.0.0.1', '::1' -and $_.LocalPort -lt 49152 } |
    Sort-Object LocalPort, OwningProcess -Unique | ForEach-Object {
        [ordered]@{
            porta    = [int]$_.LocalPort
            endereco = if ($_.LocalAddress -in '0.0.0.0', '::') { 'todas as redes' } else { $_.LocalAddress }
            processo = $nomesProc[[int]$_.OwningProcess]
            pid      = [int]$_.OwningProcess
            servico  = $servicosConhecidos[[int]$_.LocalPort]
        }
    })
$arriscadas = @($portas | Where-Object { $_.porta -in 21, 23, 5900 })
if ($arriscadas) {
    Add-Check 'Segurança' 'Portas de risco abertas' (($arriscadas | ForEach-Object { "$($_.porta) ($($_.servico))" }) -join ', ') 'aviso' `
        'FTP, Telnet e VNC trafegam sem criptografia adequada. Feche ou troque por alternativas seguras.'
}

$compartilhamentos = @(Get-SmbShare | Where-Object { $_.Name -notmatch '\$$' } | ForEach-Object {
    [ordered]@{ nome = $_.Name; caminho = Get-Texto $_.Path; descricao = Get-Texto $_.Description }
})

$seguranca = [ordered]@{
    administradores   = $administradores
    portas            = $portas
    compartilhamentos = $compartilhamentos
    politicaExecucao  = [string](Get-ExecutionPolicy -Scope LocalMachine)
}

# =================================================================== atualizações
Write-Etapa 'Atualizações'
$hf = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
if ($hf) {
    $dias = [math]::Round(((Get-Date) - $hf.InstalledOn).TotalDays)
    Add-Check 'Atualizações' 'Última atualização instalada' ("{0} em {1:dd/MM/yyyy} (há {2} dias)" -f $hf.HotFixID, $hf.InstalledOn, $dias) `
        (Get-Faixa $dias 45 90) 'Rode o Windows Update.'
}
$reiniciar = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
             (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
Add-Check 'Atualizações' 'Reinício pendente' $(if ($reiniciar) { 'Sim, o Windows está esperando reiniciar' } else { 'Não' }) `
    $(if ($reiniciar) { 'aviso' } else { 'ok' }) 'Reinicie para concluir as atualizações.'

# =================================================================== eventos
Write-Etapa "Erros do Windows (últimos $DiasEventos dias)"
$eventos = Get-WinEvent -FilterHashtable @{ LogName = 'System', 'Application'; Level = 1, 2; StartTime = (Get-Date).AddDays(-$DiasEventos) } -MaxEvents 1000
$quedas  = @($eventos | Where-Object { $_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' -and $_.Id -eq 41 })
Add-Check 'Eventos' 'Desligamentos inesperados' ("{0} no período" -f $quedas.Count) `
    $(if ($quedas.Count -ge 3) { 'critico' } elseif ($quedas.Count -ge 1) { 'aviso' } else { 'ok' }) `
    'Desligou sem fechar o Windows: falta de energia, bateria, superaquecimento ou tela azul.'

$grupos = $eventos | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 8
if (-not $grupos) { Add-Check 'Eventos' 'Erros registrados' 'Nenhum erro no período' 'ok' }
foreach ($g in $grupos) {
    $ultimo = $g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
    $msg = (($ultimo.Message -split "`r?`n")[0])
    if ($msg.Length -gt 160) { $msg = $msg.Substring(0, 157) + '...' }
    Add-Check 'Eventos' ("{0} (ID {1})" -f $ultimo.ProviderName, $ultimo.Id) ("{0}x, último em {1:dd/MM HH:mm}" -f $g.Count, $ultimo.TimeCreated) `
        $(if ($g.Count -ge 20) { 'aviso' } else { 'info' }) $msg
}

# =================================================================== programas instalados
Write-Etapa 'Programas instalados'
$chaves = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
$programas = @(Get-ItemProperty $chaves |
    Where-Object { $_.DisplayName -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName } |
    Sort-Object DisplayName -Unique | ForEach-Object {
        [ordered]@{
            nome      = Get-Texto $_.DisplayName
            versao    = Get-Texto $_.DisplayVersion
            editor    = Get-Texto $_.Publisher
            instalado = if ($_.InstallDate -match '^\d{8}$') { '{0}/{1}/{2}' -f $_.InstallDate.Substring(6, 2), $_.InstallDate.Substring(4, 2), $_.InstallDate.Substring(0, 4) } else { $null }
            tamanho   = if ($_.EstimatedSize) { [int64]$_.EstimatedSize * 1KB } else { $null }
        }
    })

# =================================================================== dispositivos e drivers
Write-Etapa 'Dispositivos e drivers'
$codigosPnp = @{
    1 = 'Não está configurado corretamente'; 3 = 'Driver corrompido ou sem memória'; 10 = 'O dispositivo não pode iniciar'
    12 = 'Sem recursos livres'; 14 = 'Precisa reiniciar o computador'; 18 = 'Reinstale o driver'; 19 = 'Configuração corrompida no registro'
    22 = 'Desativado'; 24 = 'Ausente ou não funciona'; 28 = 'Driver não instalado'; 31 = 'Não está funcionando corretamente'
    39 = 'Driver corrompido ou ausente'; 43 = 'O Windows parou o dispositivo porque ele reportou problema'; 52 = 'Assinatura do driver não verificada'
}
$dispositivos = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' |
    Where-Object { $_.ConfigManagerErrorCode -ne 45 -and $_.Present -ne $false } | ForEach-Object {
        $cod = [int]$_.ConfigManagerErrorCode
        [ordered]@{
            nome     = Get-Texto $(if ($_.Name) { $_.Name } else { $_.DeviceID })
            classe   = Get-Texto $_.PNPClass
            codigo   = $cod
            problema = if ($codigosPnp.ContainsKey($cod)) { $codigosPnp[$cod] } else { "Código $cod" }
        }
    })
$comErro = @($dispositivos | Where-Object { $_.codigo -ne 22 })
Add-Check 'Confiabilidade' 'Gerenciador de Dispositivos' $(if ($comErro) { "$($comErro.Count) com problema: $((@($comErro | ForEach-Object { $_.nome }) | Select-Object -First 3) -join ', ')" } else { 'Todos os dispositivos funcionando' }) `
    $(if ($comErro) { 'aviso' } else { 'ok' }) 'Dispositivo com ponto de exclamação: reinstale o driver pelo site do fabricante do equipamento.'

$drivers = @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.DriverVersion } | ForEach-Object {
    $dd = $_.DriverDate
    [ordered]@{
        dispositivo = Get-Texto $_.DeviceName
        classe      = Get-Texto $_.DeviceClass
        versao      = Get-Texto $_.DriverVersion
        data        = Format-Data $dd
        idade       = if ($dd -is [datetime] -and $dd.Year -gt 1990) { [math]::Round(((Get-Date) - $dd).TotalDays / 365, 1) } else { $null }
        fornecedor  = Get-Texto $_.DriverProviderName
        assinado    = [bool]$_.IsSigned
    }
} | Sort-Object { $_.dispositivo }, { $_.versao } -Unique)

# =================================================================== confiabilidade (Monitor de Confiabilidade do Windows)
Write-Etapa 'Confiabilidade (30 dias)'
$desde = [Management.ManagementDateTimeConverter]::ToDmtfDateTime((Get-Date).Date.AddDays(-29))
$indices = @(Get-CimInstance Win32_ReliabilityStabilityMetrics -Filter "TimeGenerated >= '$desde'" | Sort-Object TimeGenerated |
    Group-Object { $_.TimeGenerated.ToString('yyyy-MM-dd') } | ForEach-Object {
        $u = $_.Group[-1]
        [ordered]@{ dia = $u.TimeGenerated.ToString('dd/MM'); indice = [math]::Round($u.SystemStabilityIndex, 2) }
    })
$travas = @(Get-CimInstance Win32_ReliabilityRecords -Filter "TimeGenerated >= '$desde'" |
    Where-Object { $_.SourceName -in 'Application Error', 'Application Hang' -and $_.ProductName } |
    Group-Object ProductName | Sort-Object Count -Descending | Select-Object -First 12 | ForEach-Object {
        $u = $_.Group | Sort-Object TimeGenerated -Descending | Select-Object -First 1
        [ordered]@{
            programa = Get-Texto $_.Name
            vezes    = $_.Count
            ultima   = Format-Data $u.TimeGenerated 'dd/MM HH:mm'
            tipo     = if (@($_.Group | ForEach-Object { $_.SourceName }) -contains 'Application Hang') { 'Travou' } else { 'Fechou com erro' }
        }
    })
$indiceAtual = if ($indices) { $indices[-1].indice } else { $null }
if ($null -ne $indiceAtual) {
    Add-Check 'Confiabilidade' 'Índice de estabilidade' ("{0:N1} de 10" -f $indiceAtual) (Get-Faixa $indiceAtual 5 3 -MenorPior) `
        'Índice baixo indica travamentos, telas azuis ou falhas frequentes nos últimos dias. Veja quais programas mais travaram.'
}
$piorTrava = $travas | Select-Object -First 1
if ($piorTrava -and $piorTrava.vezes -ge 5) {
    Add-Check 'Confiabilidade' 'Programa que mais travou' ("{0}: {1}x em 30 dias" -f $piorTrava.programa, $piorTrava.vezes) 'aviso' `
        'Atualize ou reinstale o programa. Se for o Office ou o navegador, desative complementos.'
}

# =================================================================== nota e resumo
$avisos   = @($checks | Where-Object Status -eq 'aviso').Count
$criticos = @($checks | Where-Object Status -eq 'critico').Count
$oks      = @($checks | Where-Object Status -eq 'ok').Count
$nota     = [math]::Max(0, 100 - $avisos * 5 - $criticos * 15)
$veredito = if ($nota -ge 85) { 'Saudável' } elseif ($nota -ge 60) { 'Precisa de atenção' } else { 'Precisa de manutenção' }

$problemas = $checks | Where-Object { $_.Status -in 'aviso', 'critico' } | Sort-Object { if ($_.Status -eq 'critico') { 0 } else { 1 } }
$resumo = @(
    "Raio-X do PC - $env:COMPUTERNAME - $(Get-Date -Format 'dd/MM/yyyy HH:mm')"
    "$($placa.fabricante) $($placa.modelo) | $($cpu.nome) | $(Format-Bytes $memoria.instalada) RAM"
    "Nota: $nota/100 ($veredito) | $criticos crítico(s), $avisos aviso(s)"
    ''
) + $(if ($problemas) { $problemas | ForEach-Object { "[{0}] {1} > {2}: {3}" -f $_.Status.ToUpper(), $_.Secao, $_.Item, $_.Valor } } else { 'Nenhum problema encontrado.' })

# Histórico deste PC: cada execução guarda um resumo para mostrar a evolução
$arqHist = Join-Path (Join-Path $Saida 'historico') "$env:COMPUTERNAME.json"
$historico = @()
if (Test-Path $arqHist) { $historico = @((Get-Content $arqHist -Raw | ConvertFrom-Json) | ForEach-Object { $_ }) }
$volSistema = $volumes | Where-Object { $_.letra -eq $env:SystemDrive } | Select-Object -First 1
$historico += [pscustomobject][ordered]@{
    data         = Get-Date -Format 'dd/MM/yyyy HH:mm'
    nota         = $nota
    avisos       = $avisos
    criticos     = $criticos
    ramUso       = $memoria.usoPct
    discoLivre   = if ($volSistema) { [math]::Round($volSistema.livre / $volSistema.tamanho * 100, 1) } else { $null }
    bateria      = if ($bateria) { $bateria.saude } else { $null }
    estabilidade = $indiceAtual
}
$historico = @($historico | Select-Object -Last 100)

$dados = [ordered]@{
    meta = [ordered]@{
        versao     = $versao
        computador = $env:COMPUTERNAME
        data       = Get-Date -Format "dd/MM/yyyy 'às' HH:mm"
        duracao    = [math]::Round(((Get-Date) - $inicio).TotalSeconds, 1)
        admin      = $isAdmin
        diasEventos = $DiasEventos
    }
    saude = [ordered]@{
        nota = $nota; veredito = $veredito; criticos = $criticos; avisos = $avisos; oks = $oks
        resumo = ($resumo -join "`n")
        checks = @($checks)
    }
    sistema   = $sistema
    placa     = $placa
    cpu       = $cpu
    memoria   = $memoria
    gpus      = $gpus
    monitores = $monitores
    discos    = $discos
    volumes   = $volumes
    rede      = $adaptadores
    wifi      = $wifi
    bateria   = $bateria
    programas = $programas
    seguranca = $seguranca
    dispositivos = $dispositivos
    drivers   = $drivers
    estabilidade = [ordered]@{ indices = $indices; travas = $travas }
    historico = $historico
}

# =================================================================== sensores ao vivo
# Lê contadores brutos de desempenho. A taxa de cada sensor é a diferença entre duas leituras.
$baseMhz = [double]$cpu.clockBase
$script:amostraAnterior = $null

function Get-AmostraBruta {
    [ordered]@{
        t     = [Diagnostics.Stopwatch]::GetTimestamp()
        cpu   = @(Get-CimInstance Win32_PerfRawData_PerfOS_Processor -Property Name, PercentProcessorTime, Timestamp_Sys100NS)
        clk   = @(Get-CimInstance Win32_PerfRawData_Counters_ProcessorInformation -Property Name, PercentProcessorPerformance, PercentProcessorPerformance_Base)
        disco = @(Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -Property Name, DiskReadBytesPersec, DiskWriteBytesPersec, PercentIdleTime, Timestamp_Sys100NS)
        rede  = @(Get-CimInstance Win32_PerfRawData_Tcpip_NetworkInterface -Property Name, BytesReceivedPersec, BytesSentPersec)
        gpu   = @(Get-CimInstance Win32_PerfRawData_GPUPerformanceCounters_GPUEngine -Property Name, UtilizationPercentage, Timestamp_Sys100NS)
    }
}

function ConvertTo-Indice([object[]]$Lista) { $h = @{}; foreach ($x in $Lista) { $h[$x.Name] = $x }; $h }

function Get-Sensores {
    $atual = Get-AmostraBruta
    $ant   = $script:amostraAnterior
    if (-not $ant) { Start-Sleep -Milliseconds 700; $ant = $atual; $atual = Get-AmostraBruta }
    $script:amostraAnterior = $atual
    $seg = [math]::Max(0.001, ($atual.t - $ant.t) / [Diagnostics.Stopwatch]::Frequency)

    # Uso por thread: 1 - (tempo ocioso / tempo decorrido)
    $i = ConvertTo-Indice $ant.cpu; $uso = @{}
    foreach ($x in $atual.cpu) {
        $o = $i[$x.Name]; if (-not $o) { continue }
        $dt = [double]$x.Timestamp_Sys100NS - $o.Timestamp_Sys100NS; if ($dt -le 0) { continue }
        $uso[$x.Name] = [math]::Round([math]::Max(0, [math]::Min(100, 100 * (1 - ([double]$x.PercentProcessorTime - $o.PercentProcessorTime) / $dt))), 1)
    }

    # Clock efetivo: "% de desempenho do processador" x clock base (passa de 100% no turbo)
    $i = ConvertTo-Indice $ant.clk; $clk = @{}
    foreach ($x in $atual.clk) {
        $o = $i[$x.Name]; if (-not $o) { continue }
        $db = [double]$x.PercentProcessorPerformance_Base - $o.PercentProcessorPerformance_Base; if ($db -le 0) { continue }
        $clk[$x.Name] = [math]::Round($baseMhz * (([double]$x.PercentProcessorPerformance - $o.PercentProcessorPerformance) / $db) / 100)
    }
    $clocks = @($clk.Keys | Where-Object { $_ -match '^\d+,\d+$' } |
                Sort-Object { [int]($_ -split ',')[0] }, { [int]($_ -split ',')[1] } | ForEach-Object { $clk[$_] })

    # Temperaturas das zonas térmicas ACPI (nem todo notebook informa)
    $temps = @(Get-CimInstance Win32_PerfRawData_Counters_ThermalZoneInformation | ForEach-Object {
        $k = if ($_.HighPrecisionTemperature) { $_.HighPrecisionTemperature / 10 } else { $_.Temperature }
        if ($k -gt 200) { [ordered]@{ nome = 'Zona ' + ($_.Name -replace '^\\_TZ\.', ''); c = [math]::Round($k - 273.15, 1) } }
    })

    $m = Get-CimInstance Win32_PerfRawData_PerfOS_Memory -Property AvailableBytes, CommittedBytes, CommitLimit
    $usada = $ramTotal - [int64]$m.AvailableBytes

    $i = ConvertTo-Indice $ant.disco
    $discosVivo = @(foreach ($x in $atual.disco | Where-Object Name -ne '_Total') {
        $o = $i[$x.Name]; if (-not $o) { continue }
        $dt = [double]$x.Timestamp_Sys100NS - $o.Timestamp_Sys100NS
        [ordered]@{
            nome    = "Disco $($x.Name)"
            leitura = [math]::Round(([double]$x.DiskReadBytesPersec - $o.DiskReadBytesPersec) / $seg)
            escrita = [math]::Round(([double]$x.DiskWriteBytesPersec - $o.DiskWriteBytesPersec) / $seg)
            ativo   = if ($dt -gt 0) { [math]::Round([math]::Max(0, [math]::Min(100, 100 - 100 * ([double]$x.PercentIdleTime - $o.PercentIdleTime) / $dt)), 1) } else { $null }
        }
    })

    $i = ConvertTo-Indice $ant.rede
    $redeVivo = @(foreach ($x in $atual.rede | Where-Object { $_.BytesReceivedPersec -gt 0 }) {
        $o = $i[$x.Name]; if (-not $o) { continue }
        [ordered]@{
            nome = $x.Name
            rx   = [math]::Max(0, [math]::Round(([double]$x.BytesReceivedPersec - $o.BytesReceivedPersec) / $seg))
            tx   = [math]::Max(0, [math]::Round(([double]$x.BytesSentPersec - $o.BytesSentPersec) / $seg))
        }
    })

    # GPU: soma o tempo de cada motor entre todos os processos; o uso de cada tipo é o motor mais ocupado
    $i = ConvertTo-Indice $ant.gpu; $porMotor = @{}
    foreach ($x in $atual.gpu) {
        $o = $i[$x.Name]; if (-not $o) { continue }
        $dt = [double]$x.Timestamp_Sys100NS - $o.Timestamp_Sys100NS; if ($dt -le 0) { continue }
        $motor = $x.Name -replace '^pid_\d+_', ''
        $porMotor[$motor] = [double]$porMotor[$motor] + 100 * ([double]$x.UtilizationPercentage - $o.UtilizationPercentage) / $dt
    }
    $porTipo = @{}
    foreach ($k in $porMotor.Keys) {
        if ($k -match 'engtype_(.+)$') { $t = $Matches[1]; $porTipo[$t] = [math]::Max([double]$porTipo[$t], [math]::Min(100, $porMotor[$k])) }
    }
    $memGpu = Get-CimInstance Win32_PerfRawData_GPUPerformanceCounters_GPUAdapterMemory
    $gpuVivo = if ($porTipo.Count) {
        [ordered]@{
            total = [math]::Round((@($porTipo.Values) | Measure-Object -Maximum).Maximum, 1)
            d3    = [math]::Round([double]$porTipo['3D'], 1)
            video = [math]::Round([double]$porTipo['VideoDecode'], 1)
            copia = [math]::Round([double]$porTipo['Copy'], 1)
            dedicada      = [int64]($memGpu | Measure-Object DedicatedUsage -Sum).Sum
            compartilhada = [int64]($memGpu | Measure-Object SharedUsage -Sum).Sum
        }
    }

    $batVivo = $null
    $b = Get-CimInstance Win32_Battery | Select-Object -First 1
    if ($b) {
        $bs = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus | Select-Object -First 1
        $batVivo = [ordered]@{
            carga  = [int]$b.EstimatedChargeRemaining
            taxa   = if ($bs.ChargeRate) { [int]$bs.ChargeRate } elseif ($bs.DischargeRate) { -[int]$bs.DischargeRate } else { 0 }
            tensao = if ($bs.Voltage) { [math]::Round($bs.Voltage / 1000, 2) } else { $null }
        }
    }

    [ordered]@{
        cpu     = [ordered]@{ uso = $uso['_Total']; clock = $clk['_Total']; threads = @($uso.Keys | Where-Object { $_ -ne '_Total' } | Sort-Object { [int]$_ } | ForEach-Object { $uso[$_] }); clocks = $clocks }
        temps   = $temps
        mem     = [ordered]@{ usada = $usada; total = $ramTotal; pct = [math]::Round($usada / $ramTotal * 100, 1); commit = [int64]$m.CommittedBytes }
        gpu     = $gpuVivo
        discos  = $discosVivo
        rede    = $redeVivo
        bateria = $batVivo
    }
}

# =================================================================== saída
$dados.meta.aoVivo = $false
. (Join-Path $PSScriptRoot 'lib\PaginaSegura.ps1')
$modelo = [System.IO.File]::ReadAllText($template, [System.Text.Encoding]::UTF8)
$html = New-PaginaSegura -Template $modelo -Json ($dados | ConvertTo-Json -Depth 8 -Compress) -Raiz $PSScriptRoot

New-Item -ItemType Directory -Path $Saida -Force | Out-Null
$arquivo = Join-Path $Saida ("RaioX-{0}-{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm'))
[System.IO.File]::WriteAllText($arquivo, $html, [System.Text.UTF8Encoding]::new($false))
# JSON com todos os dados, usado pelo Frota.ps1 para montar o painel de vários computadores
[System.IO.File]::WriteAllText([System.IO.Path]::ChangeExtension($arquivo, '.json'), ($dados | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
New-Item -ItemType Directory -Path (Split-Path $arqHist) -Force | Out-Null
[System.IO.File]::WriteAllText($arqHist, (ConvertTo-Json -InputObject $historico -Depth 3), [System.Text.UTF8Encoding]::new($false))

$cor = if ($nota -ge 85) { 'Green' } elseif ($nota -ge 60) { 'Yellow' } else { 'Red' }
Write-Host ''
Write-Host "  Nota: $nota/100 ($veredito)" -ForegroundColor $cor
Write-Host "  $criticos crítico(s), $avisos aviso(s), $oks OK" -ForegroundColor DarkGray
Write-Host "  Relatório: $arquivo" -ForegroundColor DarkGray
Write-Host ''

if (-not $AoVivo) {
    if (-not $SemAbrir) { Start-Process $arquivo }
    return
}

# =================================================================== servidor do modo ao vivo
# Escuta só em 127.0.0.1: nada fica acessível pela rede.
$dados.meta.aoVivo = $true
$htmlVivo = [System.Text.Encoding]::UTF8.GetBytes((New-PaginaSegura -Template $modelo -Json ($dados | ConvertTo-Json -Depth 8 -Compress) -Raiz $PSScriptRoot))
$host_   = "127.0.0.1:$Porta"
$url     = "http://$host_/"
$servidor = [System.Net.HttpListener]::new()
$servidor.Prefixes.Add($url)
try { $servidor.Start() } catch {
    Write-Host "  Não consegui abrir a porta $Porta. Tente outra com -Porta 8790." -ForegroundColor Red
    return
}
$null = Get-Sensores   # primeira leitura de referência
Write-Host "  Monitoramento ao vivo em $url" -ForegroundColor Green
Write-Host '  Deixe esta janela aberta. Para encerrar: Ctrl+C ou o botão Encerrar no painel.' -ForegroundColor DarkGray
if (-not $SemAbrir) { Start-Process "$($url)#sensores" }

$continuar = $true
try {
    while ($continuar -and $servidor.IsListening) {
        $espera = $servidor.BeginGetContext($null, $null)
        while (-not $espera.AsyncWaitHandle.WaitOne(300)) { }   # laço curto: o Ctrl+C continua funcionando
        $ctx = $servidor.EndGetContext($espera)
        $req = $ctx.Request; $res = $ctx.Response
        $res.Headers.Add('Cache-Control', 'no-store')
        $corpo = [byte[]]@()
        if ($req.Headers['Host'] -ne $host_) {
            $res.StatusCode = 403                                 # bloqueia DNS rebinding
        } else {
            switch ($req.Url.AbsolutePath) {
                '/' {
                    $res.ContentType = 'text/html; charset=utf-8'; $corpo = $htmlVivo
                }
                '/sensores' {
                    $res.ContentType = 'application/json; charset=utf-8'
                    $corpo = [System.Text.Encoding]::UTF8.GetBytes((Get-Sensores | ConvertTo-Json -Depth 6 -Compress))
                }
                '/encerrar' {
                    if ($req.HttpMethod -eq 'POST' -and $req.Headers['Origin'] -eq "http://$host_") { $continuar = $false; $res.StatusCode = 204 }
                    else { $res.StatusCode = 403 }
                }
                default { $res.StatusCode = 404 }
            }
        }
        if ($corpo.Length) { $res.OutputStream.Write($corpo, 0, $corpo.Length) }
        $res.Close()
    }
} finally {
    $servidor.Stop(); $servidor.Close()
    Write-Host '  Monitoramento encerrado.' -ForegroundColor DarkGray
}
