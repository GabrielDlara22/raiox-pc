# 🩻 Raio-X do PC

**Inventário detalhado de hardware e diagnóstico de saúde de um PC Windows, num painel interativo gerado por um único script PowerShell.**

Feito por quem vive o suporte de TI. Em vez de abrir dez janelas e três programas diferentes para descobrir que pente de memória está no slot 2, por que o notebook está lento ou por que o Wi-Fi vive caindo, você roda um script e recebe tudo num painel só: o hardware em detalhe, o que está errado e como resolver.

![Testes](../../actions/workflows/testes.yml/badge.svg)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?logo=powershell&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows&logoColor=white)
![Bootstrap](https://img.shields.io/badge/Bootstrap-5.3-7952B3?logo=bootstrap&logoColor=white)
![Chart.js](https://img.shields.io/badge/Chart.js-4-FF6384?logo=chartdotjs&logoColor=white)
![Licença](https://img.shields.io/badge/licen%C3%A7a-MIT-blue)

<!-- ![Exemplo do painel](docs/exemplo.png) -->
<!-- TODO: adicionar print do painel tirado de um PC de teste -->


## O que tem no painel

| Aba | O que mostra |
|---|---|
| 🩺 **Visão geral** | Nota de saúde de 0 a 100, lista do que precisa de atenção (com dica de como resolver) e resumo do hardware |
| 🌡️ **Sensores** *(modo ao vivo)* | Atualiza a cada 2 s: uso e clock efetivo de cada thread, temperaturas, uso e memória da GPU, leitura e escrita dos discos, tráfego de rede e potência da bateria. Mostra atual, mínimo, máximo e média de cada sensor, com gráficos e exportação em CSV |
| 🧠 **Processador** | Modelo, soquete, núcleos e threads, clock base e atual, caches L1/L2/L3, virtualização, conjuntos de instruções (SSE, AVX, AVX2...) e gráfico de uso por núcleo |
| 🧩 **Memória** | Cada pente em cada slot (fabricante, part number, tipo DDR, velocidade, formato, tensão), slots livres, capacidade máxima da placa, uso e os programas que mais consomem RAM |
| 🔧 **Placa-mãe** | Fabricante, modelo e série do equipamento e da placa, BIOS/UEFI, Secure Boot, TPM e dispositivos de áudio |
| 🎮 **Vídeo e telas** | Placas de vídeo (memória, driver, resolução, taxa de atualização) e monitores (tamanho em polegadas, ano de fabricação, série) |
| 💾 **Armazenamento** | Saúde física de cada disco, tipo e barramento (NVMe, SATA, USB), temperatura, desgaste e horas ligado, e uso de cada unidade |
| 📶 **Rede** | Teste de gateway, DNS e internet, detalhes do Wi-Fi e **analisador de canais**: todas as redes ao redor em gráfico por canal (2,4 e 5 GHz), com aviso de canal congestionado |
| 🔋 **Bateria** | Carga, **saúde real** (capacidade atual x original), ciclos, fabricante, química e **gráfico da capacidade ao longo do tempo** |
| 🛡️ **Segurança** | Auditoria somente leitura: antivírus, firewall, Secure Boot, UAC, SMBv1, login automático, RDP e NLA, conta Convidado, ativação do Windows, **administradores locais**, **portas abertas para a rede** (com o programa responsável) e pastas compartilhadas |
| 📉 **Confiabilidade** | **Índice de estabilidade** do Windows nos últimos 30 dias, programas que mais travaram, dispositivos com problema no Gerenciador de Dispositivos e **histórico deste PC** a cada execução |
| 🧩 **Drivers** | Todos os drivers com versão, data e idade, destaque para os antigos e os sem assinatura, com filtro dos genéricos da Microsoft |
| 🪟 **Sistema** | Versão e build do Windows, antivírus, firewall, BitLocker, atualizações, erros recentes do Windows e programas que iniciam com o sistema |
| 📦 **Programas** | Todos os programas instalados, com busca |

## Destaques

- **Um comando, nada para instalar:** só PowerShell, que já vem no Windows.
- **Painel autocontido:** um único arquivo `.html` para anexar no chamado ou mandar por e-mail.
- **Busca global (Ctrl+K):** encontra qualquer coisa em todas as abas (MAC, part number, driver, programa) com busca aproximada via Fuse.js.
- **Copiar resumo:** gera um texto pronto para colar no chamado, só com o que está errado.
- **Exportar JSON:** todos os dados coletados, para integrar com outros sistemas.
- Filtro **Só problemas**, tema **claro e escuro** e versão para **impressão**.
- **Privacidade:** nada sai do computador. O único acesso externo é um teste de conectividade no endpoint oficial da Microsoft.
- Funciona em **PowerShell 5.1 e 7+**, com Windows em português ou inglês.

## Como usar

```powershell
# 1. Baixe o projeto e entre na pasta
cd raiox-pc

# 2. Rode (como administrador você também vê temperatura dos discos, BitLocker e TPM)
.\RaioX.ps1
```

O painel abre sozinho no navegador e fica salvo em `.\relatorios\`.

Se o Windows bloquear o script, libere só para essa sessão:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```

### Modo ao vivo (sensores em tempo real)

```powershell
.\RaioX.ps1 -AoVivo
```

O script gera o relatório e abre um servidor **só neste computador** (`127.0.0.1`). O painel ganha a aba **Sensores**, que atualiza a cada 2 segundos enquanto a janela do PowerShell estiver aberta. Para parar, use o botão **Encerrar** no painel ou `Ctrl+C`.

> Temperaturas vêm das zonas térmicas ACPI que o Windows expõe, e nem todo notebook informa. Voltagens e rotação de ventoinhas exigem um driver de kernel próprio, então ficam de fora de propósito: o Raio-X não instala nada.

### Painel da frota (vários computadores)

Cada execução também salva um `.json` com todos os dados. O `Frota.ps1` junta o relatório mais recente de cada computador num painel só: nota, problemas, hardware, disco livre, bateria, estabilidade, versão do Windows e drivers antigos, com gráficos, busca, ordenação por coluna e exportação em CSV.

```powershell
# Em cada computador (por GPO, tarefa agendada ou ferramenta de acesso remoto):
.\RaioX.ps1 -Saida \\servidor\ti\raiox -SemAbrir

# No seu computador:
.\Frota.ps1 -Pasta \\servidor\ti\raiox
```

### Parâmetros

| Parâmetro | Padrão | Descrição |
|---|---|---|
| `-Saida` | `.\relatorios` | Pasta onde o relatório é salvo |
| `-DiasEventos` | `7` | Quantos dias de erros do Windows analisar (1 a 60) |
| `-SemAbrir` | | Não abre o navegador ao final (útil em automação) |
| `-AoVivo` | | Liga o monitoramento de sensores em tempo real |
| `-Porta` | `8765` | Porta local usada pelo modo ao vivo |

```powershell
.\RaioX.ps1 -Saida \\servidor\ti\relatorios -DiasEventos 3 -SemAbrir
```

## Como funciona

```
RaioX.ps1  ──coleta──▶  CIM/WMI, registro, netsh, powercfg, Event Log
    │
    └──▶ monta um objeto com tudo ──▶ JSON ──▶ injeta no template.html ──▶ relatorios/RaioX-<PC>-<data>.html
```

- **`RaioX.ps1`** coleta os dados e faz as verificações de saúde. Não usa nenhum módulo externo.
- **`Frota.ps1`** + **`frota-template.html`** montam o painel de vários computadores a partir dos JSON.
- **`template.html`** é o painel: Bootstrap 5, Bootstrap Icons, Chart.js e Fuse.js. Ele lê o JSON embutido e desenha as abas e os gráficos.
- **`lib/PaginaSegura.ps1`** embute as bibliotecas e aplica a política de segurança (veja abaixo).
- **O relatório é um arquivo único que funciona sem internet.** Pode ir por e-mail, pendrive ou anexo de chamado.

## Segurança

O relatório roda no navegador de quem abre, então ele foi feito para não confiar em nada de fora:

- **Nenhuma chamada externa.** Bibliotecas e fonte de ícones vão embutidas no HTML. As fontes são as do próprio Windows (Segoe UI e Cascadia Mono). Abrir o relatório não avisa nenhum servidor.
- **Bibliotecas verificadas.** `tools/Atualizar-Bibliotecas.ps1` baixa cada biblioteca com **versão fixa** e confere o SHA-256 com o hash publicado pelo jsDelivr antes de gravar em `vendor/`. A cada relatório, o `RaioX.ps1` confere os hashes de novo. Se algum arquivo tiver sido alterado, ele não é usado e o relatório cai para o CDN com **Subresource Integrity**, e o navegador recusa qualquer arquivo diferente do original.
- **Content-Security-Policy por hash.** Cada relatório leva uma CSP com `default-src 'none'` e o SHA-256 de cada script da página. Só rodam os scripts que estão no arquivo. Nada de `unsafe-inline` para scripts, eventos inline, `eval` ou conexões para outros sites.
- **Dados escapados.** Tudo o que vem do computador (nome de rede Wi-Fi, nome de programa etc.) é escapado antes de virar HTML. Há teste automatizado para um nome malicioso como `</script><script>...`.
- **Somente leitura.** O `RaioX.ps1` só consulta o Windows. Não altera configuração, não instala nada e não envia dados.
- **Modo ao vivo** preso em `127.0.0.1`, com checagem do cabeçalho `Host` (contra DNS rebinding) e encerramento só por `POST` da mesma origem.

## Testes

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser
Invoke-Pester .\tests
```

São 25 testes com [Pester](https://pester.dev): sintaxe e codificação dos scripts, [PSScriptAnalyzer](https://github.com/PowerShell/PSScriptAnalyzer), integridade das bibliotecas, CSP, escape de dados, fallback com SRI e o painel da frota a partir de um relatório fictício (`tests/fixtures`). O **GitHub Actions** roda tudo no PowerShell 5.1 e 7 a cada envio e ainda gera um Raio-X de uma máquina Windows limpa, disponível para download na execução.

Alguns detalhes técnicos que valem a leitura no código:

- **Uso de CPU por núcleo** calculado com duas leituras dos contadores brutos (`Win32_PerfRawData`), sem depender dos nomes de contador, que mudam com o idioma do Windows.
- **Conjuntos de instruções** lidos direto da API do Windows (`IsProcessorFeaturePresent`) via P/Invoke.
- **Saúde da bateria** pelo `powercfg /batteryreport`, que funciona sem administrador.
- **Fabricante da memória** traduzido do código JEDEC quando o Windows só informa o código.
- **Clock efetivo** de cada thread a partir do contador "% de desempenho do processador", que passa de 100% no turbo.
- **Uso da GPU** somando o tempo de cada motor (3D, decodificação, cópia) entre todos os processos, como faz o Gerenciador de Tarefas.
- **Servidor do modo ao vivo** com `HttpListener` preso em `127.0.0.1`, com checagem do cabeçalho `Host` contra DNS rebinding.

## Como a nota é calculada

Começa em **100**. Cada item em **Atenção** tira 5 pontos e cada item **Crítico** tira 15.

| Nota | Veredito |
|---|---|
| 85 a 100 | 🟢 Saudável |
| 60 a 84 | 🟡 Precisa de atenção |
| 0 a 59 | 🔴 Precisa de manutenção |

## Por que este projeto existe

No suporte, a maior parte do tempo vai em **descobrir** o problema, não em resolver. Um caso real que motivou a verificação de Wi-Fi: notebooks com placa Realtek que perdiam o Wi-Fi depois de um tempo de uso. A causa estava na combinação de driver antigo com economia de energia da placa sem fio, duas coisas que o Raio-X agora aponta logo de cara.

## Roadmap

- [x] Painel consolidado de vários computadores (`Frota.ps1`)
- [x] Modo offline com as bibliotecas embutidas e verificadas
- [x] Content-Security-Policy por hash e testes automatizados no GitHub Actions
- [ ] Comparar dois relatórios do mesmo PC (antes e depois da manutenção)

## Licença

[MIT](LICENSE)
