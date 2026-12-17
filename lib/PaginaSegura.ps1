# Monta a página final do relatório: embute as bibliotecas verificadas e aplica uma
# Content-Security-Policy que só deixa rodar os scripts que estão dentro do próprio arquivo.
# Usado pelo RaioX.ps1 e pelo Frota.ps1 (dot-source).

function Get-Sha256Base64 {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { [Convert]::ToBase64String($sha.ComputeHash($Bytes)) } finally { $sha.Dispose() }
}

function Get-BibliotecasHtml {
    <#
      Lê vendor\manifest.json, confere o SHA-256 de cada arquivo e devolve as tags <style>/<script>
      com o conteúdo embutido. Se algum arquivo faltar ou estiver alterado, usa o CDN com
      Subresource Integrity (o navegador recusa o arquivo se o hash não bater).
    #>
    param([Parameter(Mandatory)][string]$Raiz)

    $manifesto = Join-Path $Raiz 'vendor\manifest.json'
    if (-not (Test-Path $manifesto)) { throw "vendor\manifest.json não encontrado. Rode tools\Atualizar-Bibliotecas.ps1." }
    # O ForEach-Object desembrulha a lista: no PowerShell 5.1 o ConvertFrom-Json entrega o array como um item só
    $libs = @(([System.IO.File]::ReadAllText($manifesto) | ConvertFrom-Json) | ForEach-Object { $_ })

    $integros = $true
    $conteudo = @{}
    foreach ($l in $libs) {
        $arq = Join-Path $Raiz $l.local
        if (-not (Test-Path $arq)) { $integros = $false; Write-Warning "Biblioteca ausente: $($l.local)"; continue }
        $bytes = [System.IO.File]::ReadAllBytes($arq)
        if ((Get-Sha256Base64 $bytes) -ne $l.sha256) { $integros = $false; Write-Warning "Hash não confere, arquivo alterado: $($l.local)"; continue }
        $conteudo[$l.local] = $bytes
    }

    if (-not $integros) {
        Write-Warning 'Usando o CDN com verificação de integridade (SRI) no lugar dos arquivos locais.'
        $tags = foreach ($l in $libs) {
            switch ($l.tipo) {
                'css' { "<link rel=`"stylesheet`" href=`"$($l.url)`" integrity=`"sha256-$($l.sha256)`" crossorigin=`"anonymous`">" }
                'js'  { "<script src=`"$($l.url)`" integrity=`"sha256-$($l.sha256)`" crossorigin=`"anonymous`"></script>" }
            }
        }
        return [pscustomobject]@{ Html = ($tags -join "`n"); Cdn = $true }
    }

    $semMapa = { param($t) [regex]::Replace($t, '/[*/]#\s*sourceMappingURL=\S+?(\s*\*/)?(?=\s*$)', '', 'Multiline') }
    $fonte = $libs | Where-Object { $_.tipo -eq 'fonte' } | Select-Object -First 1
    $tags = foreach ($l in $libs) {
        $texto = [System.Text.Encoding]::UTF8.GetString($conteudo[$l.local])
        switch ($l.tipo) {
            'css' {
                if ($fonte -and $l.nome -eq $fonte.nome) {
                    # Troca o endereço da fonte de ícones pelo próprio arquivo em base64
                    $dataUri = 'data:font/woff2;base64,' + [Convert]::ToBase64String($conteudo[$fonte.local])
                    $texto = [regex]::Replace($texto, 'src:url\([^)]*\.woff2[^)]*\)\s*format\("woff2"\)(,url\([^)]*\)\s*format\("woff"\))?', "src:url(`"$dataUri`") format(`"woff2`")")
                }
                "<style>/* $($l.nome) $($l.versao) */`n$(& $semMapa $texto)`n</style>"
            }
            'js' { "<script>/* $($l.nome) $($l.versao) */`n$((& $semMapa $texto).Replace('</script', '<\/script'))`n</script>" }
        }
    }
    [pscustomobject]@{ Html = ($tags -join "`n"); Cdn = $false }
}

function New-PaginaSegura {
    <#
      Recebe o texto do template e os dados em JSON e devolve o HTML final:
        <!--__BIBLIOTECAS__-->  bibliotecas embutidas
        /*__DADOS__*/            dados do relatório
        <!--__CSP__-->           Content-Security-Policy com o hash de cada script do arquivo
    #>
    param(
        [Parameter(Mandatory)][string]$Template,
        [Parameter(Mandatory)][string]$Json,
        [Parameter(Mandatory)][string]$Raiz
    )
    $libs = Get-BibliotecasHtml -Raiz $Raiz
    $html = $Template.Replace('<!--__BIBLIOTECAS__-->', $libs.Html).Replace('/*__DADOS__*/', $Json.Replace('</', '<\/'))

    # Hash de cada <script> executável (o de dados é JSON e não executa)
    $hashes = foreach ($m in [regex]::Matches($html, '<script>([\s\S]*?)</script>')) {
        "'sha256-$(Get-Sha256Base64 ([System.Text.Encoding]::UTF8.GetBytes($m.Groups[1].Value)))'"
    }
    $origem = if ($libs.Cdn) { ' https://cdn.jsdelivr.net' } else { '' }
    $csp = @(
        "default-src 'none'"
        "script-src $(@($hashes) -join ' ')$origem"
        "style-src 'unsafe-inline'$origem"
        "font-src data:$origem"
        "img-src data: blob:"
        "connect-src 'self'"
        "base-uri 'none'"
        "form-action 'none'"
    ) -join '; '
    $html.Replace('<!--__CSP__-->', "<meta http-equiv=`"Content-Security-Policy`" content=`"$csp`">")
}
