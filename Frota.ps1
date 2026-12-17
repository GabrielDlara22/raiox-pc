#Requires -Version 5.1
<#
.SYNOPSIS
    Painel da frota: junta os relatórios do Raio-X de vários computadores num painel só.

.DESCRIPTION
    Lê os arquivos RaioX-*.json de uma pasta (pode ser um compartilhamento de rede), pega o relatório
    mais recente de cada computador e gera um painel HTML com nota, hardware, disco, bateria,
    Windows e problemas de cada máquina, com gráficos, busca, ordenação e exportação em CSV.

.PARAMETER Pasta
    Pasta com os relatórios (busca também nas subpastas). Padrão: .\relatorios

.PARAMETER Saida
    Arquivo HTML do painel. Padrão: Frota.html dentro da pasta dos relatórios.

.PARAMETER SemAbrir
    Não abre o painel no navegador ao terminar.

.EXAMPLE
    .\Frota.ps1

.EXAMPLE
    # Em cada PC (por GPO, tarefa agendada ou ferramenta de acesso remoto):
    .\RaioX.ps1 -Saida \\servidor\ti\raiox -SemAbrir
    # No seu PC:
    .\Frota.ps1 -Pasta \\servidor\ti\raiox
#>
[CmdletBinding()]
param(
    [string]$Pasta = (Join-Path $PSScriptRoot 'relatorios'),
    [string]$Saida,
    [switch]$SemAbrir
)

$ErrorActionPreference = 'Stop'
$template = Join-Path $PSScriptRoot 'frota-template.html'
if (-not (Test-Path $template)) { Write-Host '  frota-template.html não encontrado ao lado do script.' -ForegroundColor Red; return }
if (-not $Saida) { $Saida = Join-Path $Pasta 'Frota.html' }

$arquivos = @(Get-ChildItem $Pasta -Filter 'RaioX-*.json' -Recurse -File)
if (-not $arquivos) {
    Write-Host "  Nenhum relatório RaioX-*.json em $Pasta." -ForegroundColor Yellow
    Write-Host '  Rode o RaioX.ps1 nos computadores com -Saida apontando para essa pasta.' -ForegroundColor DarkGray
    return
}

# Fica só com o relatório mais recente de cada computador
$porPc = @{}
foreach ($a in $arquivos) {
    try { $d = [System.IO.File]::ReadAllText($a.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json }
    catch { Write-Warning "Ignorando $($a.Name): arquivo inválido."; continue }
    $pc = $d.meta.computador
    if (-not $pc) { continue }
    if (-not $porPc.ContainsKey($pc) -or $a.LastWriteTime -gt $porPc[$pc].arquivo.LastWriteTime) {
        $porPc[$pc] = @{ dados = $d; arquivo = $a }
    }
}

$maquinas = @(foreach ($item in $porPc.Values) {
    $d   = $item.dados
    $vol = @($d.volumes) | Where-Object { $_.letra -eq 'C:' } | Select-Object -First 1
    if (-not $vol) { $vol = @($d.volumes) | Select-Object -First 1 }
    $disco = @($d.discos) | Select-Object -First 1
    $html  = [System.IO.Path]::ChangeExtension($item.arquivo.FullName, '.html')
    $indices = @($d.estabilidade.indices)
    [ordered]@{
        computador   = $d.meta.computador
        relatorio    = if (Test-Path $html) { ([Uri]$html).AbsoluteUri } else { $null }
        data         = $d.meta.data
        nota         = $d.saude.nota
        veredito     = $d.saude.veredito
        criticos     = $d.saude.criticos
        avisos       = $d.saude.avisos
        fabricante   = $d.placa.fabricante
        modelo       = $d.placa.modelo
        serie        = $d.placa.serie
        cpu          = $d.cpu.nome
        nucleos      = $d.cpu.nucleos
        threads      = $d.cpu.threads
        ram          = $d.memoria.instalada
        ramTipo      = $d.memoria.tipo
        slotsLivres  = [math]::Max(0, [int]$d.memoria.slotsTotal - [int]$d.memoria.slotsUsados)
        disco        = if ($disco) { $disco.tamanho } else { $null }
        discoTipo    = if ($disco) { (@($disco.tipo, $disco.barramento) | Where-Object { $_ }) -join ' ' } else { $null }
        discoLivre   = if ($vol -and $vol.tamanho) { [math]::Round($vol.livre / $vol.tamanho * 100, 1) } else { $null }
        windows      = (@(($d.sistema.nome -replace '^Microsoft ', ''), $d.sistema.versao) | Where-Object { $_ }) -join ' '
        build        = $d.sistema.build
        ligadoHa     = $d.sistema.ligadoHa
        bateria      = if ($d.bateria) { $d.bateria.saude } else { $null }
        ciclos       = if ($d.bateria) { $d.bateria.ciclos } else { $null }
        estabilidade = if ($indices) { $indices[-1].indice } else { $null }
        driversAntigos = @($d.drivers | Where-Object { $_.fornecedor -notmatch '^Microsoft' -and $_.idade -ge 3 }).Count
        problemas    = @($d.saude.checks | Where-Object { $_.Status -in 'aviso', 'critico' } | ForEach-Object {
                            [ordered]@{ status = $_.Status; texto = "$($_.Secao) > $($_.Item): $($_.Valor)" } })
    }
})

$dados = [ordered]@{
    gerado   = Get-Date -Format "dd/MM/yyyy 'às' HH:mm"
    pasta    = $Pasta
    maquinas = $maquinas
}
. (Join-Path $PSScriptRoot 'lib\PaginaSegura.ps1')
$html = New-PaginaSegura -Template ([System.IO.File]::ReadAllText($template, [System.Text.Encoding]::UTF8)) `
                         -Json ($dados | ConvertTo-Json -Depth 6 -Compress) -Raiz $PSScriptRoot
New-Item -ItemType Directory -Path (Split-Path $Saida) -Force | Out-Null
[System.IO.File]::WriteAllText($Saida, $html, [System.Text.UTF8Encoding]::new($false))

$media = [math]::Round(($maquinas | ForEach-Object { $_.nota } | Measure-Object -Average).Average)
Write-Host ''
Write-Host "  PAINEL DA FROTA: $($maquinas.Count) computador(es), nota média $media" -ForegroundColor Yellow
Write-Host "  $Saida" -ForegroundColor DarkGray
Write-Host ''
if (-not $SemAbrir) { Start-Process $Saida }
