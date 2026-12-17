#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Rode com:  Invoke-Pester .\tests

BeforeDiscovery {
    $raizD     = Split-Path $PSScriptRoot -Parent
    $Templates = 'template.html', 'frota-template.html' | ForEach-Object { Join-Path $raizD $_ }
    $Scripts   = @(Get-ChildItem $raizD -Filter *.ps1 -Recurse | Where-Object { $_.FullName -notmatch '\\(vendor|relatorios)\\' })
}

BeforeAll {
    $script:Raiz = Split-Path $PSScriptRoot -Parent
    . (Join-Path $Raiz 'lib\PaginaSegura.ps1')

    function Get-ScriptsDaPagina([string]$Html) {
        [regex]::Matches($Html, '<script>([\s\S]*?)</script>') | ForEach-Object { $_.Groups[1].Value }
    }
}

Describe 'Scripts PowerShell' {
    It '<_.Name> não tem erro de sintaxe' -ForEach $Scripts {
        $erros = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$erros)
        $erros | Should -BeNullOrEmpty
    }
    It '<_.Name> está salvo em UTF-8 com BOM (acentos no PowerShell 5.1)' -ForEach $Scripts {
        $b = [System.IO.File]::ReadAllBytes($_.FullName)
        ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) | Should -BeTrue
    }
    It 'passa no PSScriptAnalyzer sem erros' {
        if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) { Set-ItResult -Skipped -Because 'PSScriptAnalyzer não instalado' ; return }
        $r = Invoke-ScriptAnalyzer -Path $Raiz -Recurse -Severity Error -Settings (Join-Path $Raiz 'PSScriptAnalyzerSettings.psd1')
        $r | ForEach-Object { "$($_.ScriptName):$($_.Line) $($_.RuleName) $($_.Message)" } | Should -BeNullOrEmpty
    }
}

Describe 'Templates' {
    It '<_> não carrega nada da internet' -ForEach $Templates {
        $t = [System.IO.File]::ReadAllText($_)
        $t | Should -Not -Match '<(script|link|img|iframe)[^>]+(src|href)\s*=\s*"https?://'
        $t | Should -Not -Match '@import|fonts\.googleapis'
    }
    It '<_> não usa eventos inline (onclick=...), bloqueados pela CSP' -ForEach $Templates {
        [System.IO.File]::ReadAllText($_) | Should -Not -Match '\son[a-z]+\s*='
    }
    It '<_> tem os marcadores de CSP, bibliotecas e dados' -ForEach $Templates {
        $t = [System.IO.File]::ReadAllText($_)
        $t | Should -Match '<!--__CSP__-->'
        $t | Should -Match '<!--__BIBLIOTECAS__-->'
        $t | Should -Match '/\*__DADOS__\*/'
    }
}

Describe 'Bibliotecas (vendor)' {
    It 'todas as bibliotecas do manifest batem com o SHA-256 publicado' {
        $libs = @((Get-Content (Join-Path $Raiz 'vendor\manifest.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_ })
        $libs.Count | Should -BeGreaterThan 1
        foreach ($l in $libs) {
            $arq = Join-Path $Raiz $l.local
            $arq | Should -Exist
            Get-Sha256Base64 ([System.IO.File]::ReadAllBytes($arq)) | Should -Be $l.sha256 -Because $l.local
        }
    }
    It 'todas usam versão fixa (nunca latest)' {
        (Get-Content (Join-Path $Raiz 'vendor\manifest.json') -Raw | ConvertFrom-Json).versao | Should -Match '^\d+\.\d+\.\d+$'
    }
}

Describe 'New-PaginaSegura' {
    BeforeAll {
        $script:Json = Get-Content (Join-Path $PSScriptRoot 'fixtures\RaioX-PC-EXEMPLO-20260101-0900.json') -Raw
        $script:Html = New-PaginaSegura -Template ([System.IO.File]::ReadAllText((Join-Path $Raiz 'template.html'))) -Json $Json -Raiz $Raiz
    }
    It 'embute as bibliotecas e não deixa nenhum marcador para trás' {
        $Html | Should -Not -Match '__CSP__|__BIBLIOTECAS__|__DADOS__'
        $Html | Should -Match 'chart\.js 4\.4\.4'
        $Html | Should -Match 'data:font/woff2;base64,'
    }
    It 'não referencia nenhum arquivo externo' {
        $Html | Should -Not -Match '<(script|link)[^>]+(src|href)\s*=\s*"https?://'
        $Html | Should -Not -Match 'sourceMappingURL'
    }
    It 'escapa a tag de fechamento de script vinda dos dados (sem injeção de HTML)' {
        $dados = [regex]::Match($Html, '<script id="dados" type="application/json">([\s\S]*?)</script>').Groups[1].Value
        $dados | Should -Match '<\\/script>'
        ($dados | ConvertFrom-Json).meta.computador | Should -Be 'PC-EXEMPLO'
    }
    It 'a CSP bloqueia tudo por padrão e lista o hash de cada script da página' {
        $csp = [regex]::Match($Html, 'http-equiv="Content-Security-Policy" content="([^"]+)"').Groups[1].Value
        $csp | Should -Match "default-src 'none'"
        $csp | Should -Not -Match "script-src[^;]*'unsafe-inline'"
        $scripts = @(Get-ScriptsDaPagina $Html)
        $scripts.Count | Should -BeGreaterOrEqual 3
        foreach ($s in $scripts) {
            $csp | Should -Match ([regex]::Escape("'sha256-$(Get-Sha256Base64 ([System.Text.Encoding]::UTF8.GetBytes($s)))'"))
        }
    }
    It 'usa o CDN com SRI se uma biblioteca local for adulterada' {
        $copia = Join-Path $TestDrive 'raiz'
        Copy-Item (Join-Path $Raiz 'vendor') (Join-Path $copia 'vendor') -Recurse
        Add-Content (Join-Path $copia 'vendor\fuse.js@7.0.0\dist\fuse.min.js') '/* adulterado */'
        $h = New-PaginaSegura -Template '<!--__CSP__--><!--__BIBLIOTECAS__--><script id="dados" type="application/json">/*__DADOS__*/</script>' -Json '{}' -Raiz $copia -WarningAction SilentlyContinue
        $h | Should -Match 'integrity="sha256-'
        $h | Should -Match 'crossorigin="anonymous"'
    }
}

Describe 'Frota.ps1' {
    It 'monta o painel a partir dos relatórios JSON' {
        $pasta = Join-Path $TestDrive 'relatorios'
        New-Item -ItemType Directory $pasta | Out-Null
        Copy-Item (Join-Path $PSScriptRoot 'fixtures\*.json') $pasta
        $saida = Join-Path $TestDrive 'Frota.html'
        & (Join-Path $Raiz 'Frota.ps1') -Pasta $pasta -Saida $saida -SemAbrir 6>$null
        $saida | Should -Exist
        $html = [System.IO.File]::ReadAllText($saida)
        $dados = [regex]::Match($html, '<script id="dados" type="application/json">([\s\S]*?)</script>').Groups[1].Value | ConvertFrom-Json
        $m = @($dados.maquinas)
        $m.Count | Should -Be 1
        $m[0].computador | Should -Be 'PC-EXEMPLO'
        $m[0].discoLivre | Should -Be 12
        $m[0].driversAntigos | Should -Be 1
        $m[0].estabilidade | Should -Be 7.5
    }
}
