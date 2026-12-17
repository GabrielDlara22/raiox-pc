#Requires -Version 5.1
<#
.SYNOPSIS
    Baixa as bibliotecas do painel para a pasta vendor\, conferindo a integridade de cada arquivo.

.DESCRIPTION
    Para cada biblioteca (com versão fixa), consulta a API do jsDelivr para obter o hash SHA-256
    publicado do arquivo, baixa o arquivo, confere o hash e só então grava em vendor\.
    Gera vendor\manifest.json, que o RaioX.ps1 usa para conferir os arquivos de novo antes de
    embuti-los em cada relatório. Se um arquivo for alterado, o relatório não o usa.

    Para atualizar uma biblioteca, troque a versão na lista abaixo e rode o script de novo.

.EXAMPLE
    .\tools\Atualizar-Bibliotecas.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$raiz   = Split-Path $PSScriptRoot -Parent
$vendor = Join-Path $raiz 'vendor'

# Versões fixas: nunca "latest", para o relatório ser reproduzível
$bibliotecas = @(
    @{ nome = 'bootstrap';       versao = '5.3.3';  arquivo = 'dist/css/bootstrap.min.css';        tipo = 'css' }
    @{ nome = 'bootstrap-icons'; versao = '1.11.3'; arquivo = 'font/bootstrap-icons.min.css';      tipo = 'css' }
    @{ nome = 'bootstrap-icons'; versao = '1.11.3'; arquivo = 'font/fonts/bootstrap-icons.woff2';  tipo = 'fonte' }
    @{ nome = 'chart.js';        versao = '4.4.4';  arquivo = 'dist/chart.umd.js';                 tipo = 'js' }
    @{ nome = 'fuse.js';         versao = '7.0.0';  arquivo = 'dist/fuse.min.js';                  tipo = 'js' }
)

$sha256  = [System.Security.Cryptography.SHA256]::Create()
$indices = @{}
$manifesto = foreach ($b in $bibliotecas) {
    $pacote = "$($b.nome)@$($b.versao)"

    # Hash publicado pelo jsDelivr para cada arquivo do pacote
    if (-not $indices.ContainsKey($pacote)) {
        $api = Invoke-RestMethod "https://data.jsdelivr.com/v1/packages/npm/$($pacote)?structure=flat"
        $indices[$pacote] = @{}
        foreach ($f in $api.files) { $indices[$pacote][$f.name] = $f.hash }
    }
    $esperado = $indices[$pacote]["/$($b.arquivo)"]
    if (-not $esperado) { throw "O jsDelivr não lista o arquivo $($b.arquivo) em $pacote." }

    $url   = "https://cdn.jsdelivr.net/npm/$pacote/$($b.arquivo)"
    $bytes = (Invoke-WebRequest $url -UseBasicParsing).Content
    if ($bytes -is [string]) { $bytes = [System.Text.Encoding]::UTF8.GetBytes($bytes) }
    $obtido = [Convert]::ToBase64String($sha256.ComputeHash([byte[]]$bytes))
    if ($obtido -ne $esperado) { throw "Hash não confere para $url (esperado $esperado, obtido $obtido). Nada foi gravado." }

    $local   = "vendor/$pacote/$($b.arquivo)"
    $destino = Join-Path $raiz $local
    New-Item -ItemType Directory -Path (Split-Path $destino) -Force | Out-Null
    [System.IO.File]::WriteAllBytes($destino, [byte[]]$bytes)
    Write-Host ("  OK  {0,-18} {1,-36} {2,8:N0} bytes" -f $pacote, $b.arquivo, $bytes.Length) -ForegroundColor Green

    [ordered]@{ nome = $b.nome; versao = $b.versao; arquivo = $b.arquivo; tipo = $b.tipo; local = $local; url = $url; sha256 = $obtido }
}

New-Item -ItemType Directory -Path $vendor -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $vendor 'manifest.json'), (ConvertTo-Json -InputObject @($manifesto) -Depth 3), [System.Text.UTF8Encoding]::new($false))
Write-Host "`n  manifest.json atualizado com $(@($manifesto).Count) arquivos verificados." -ForegroundColor Yellow
