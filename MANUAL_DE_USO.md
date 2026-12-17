# 📘 Manual de Uso do Sistema — Estoque Luxpryme

**Versão do Sistema:** 2.0.0 (Edição Local-First Zero-Latency — Grupos, Divisão por Categorias & BOM Inteligente)  
**Data da Edição:** Dezembro de 2026  
**Empresa:** Luxpryme Indústria Eletrônica  
**Arquiteto de Software e Administrador Geral:** Tomas Pereyra  
**Ambientes Suportados:** Windows 10/11 (Desktop), Windows 7/10/11 (Web Local) e Android 7.0+ (Celulares e Coletores)

---

## 📑 Sumário

1. [Visão Geral do Sistema](#1-visão-geral-do-sistema)
2. [Arquitetura Local-First Zero-Latency (0ms)](#2-arquitetura-local-first-zero-latency-0ms)
3. [Arquitetura de Setores: Estoque Compartilhado vs Estoques Separados (Duplicar Estoque)](#3-arquitetura-de-setores-estoque-compartilhado-vs-estoques-separados-duplicar-estoque)
4. [Controle de Acesso e Hierarquia de PINs Multi-Setor](#4-controle-de-acesso-e-hierarquia-de-pins-multi-setor)
5. [Interface do Usuário: Windows 10/11, Windows 7 (Web Local) e Android](#5-interface-do-usuário-windows-1011-windows-7-web-local-e-android)
6. [Como Navegar, Buscar Produtos (Melhor Coincidência Fluida) e Filtrar](#6-como-navegar-buscar-produtos-melhor-coincidência-fluida-e-filtrar)
7. [Gestão de Categorias, Divisão de Estoque por Categorias e Transferência Interna](#7-gestão-de-categorias-divisão-de-estoque-por-categorias-e-transferência-interna)
8. [Grupos de Produtos / Placas (Relação N:N, Posições e Alerta Visual)](#8-grupos-de-produtos--placas-relação-nn-posições-e-alerta-visual)
9. [Insumos (BOM) e Relatório de Necessidade Inteligente com Substitutos](#9-insumos-bom-e-relatório-de-necessidade-inteligente-com-substitutos)
10. [Gestão em Lote de Setores (+ Itens e - Itens)](#10-gestão-em-lote-de-setores--itens-e---itens)
11. [Movimentação de Estoque, Cliques Rápidos, Avisos Inteligentes e Carrinho](#11-movimentação-de-estoque-cliques-rápidos-avisos-inteligentes-e-carrinho)
12. [Cadastro, Edição, Unidades de Medida (Unidade, Peso, Metro, Volume) e Lixeira](#12-cadastro-edição-unidades-de-medida-unidade-peso-metro-volume-e-lixeira)
13. [Produtos Arquivados (Itens Fora de Uso com Saldo em Estoque)](#13-produtos-arquivados-itens-fora-de-uso-com-saldo-em-estoque)
14. [Relatório Completo de Setor (por Categorias), Arquivados e Grupos (PDF e CSV)](#14-relatório-completo-de-setor-por-categorias-arquivados-e-grupos-pdf-e-csv)
15. [Gerenciamento e Edição de Setores Dinâmicos](#15-gerenciamento-e-edição-de-setores-dinâmicos)
16. [Painel do Administrador e Gestão de Funcionários / PINs Multi-Setor](#16-painel-do-administrador-e-gestão-de-funcionários--pins-multi-setor)
17. [Operação 100% Offline-First e Sincronização Completa com o Supabase](#17-operação-100-offline-first-e-sincronização-completa-com-o-supabase)
18. [Detecção e Resolução de Conflitos de Estoque (Saldo Negativo)](#18-detecção-e-resolução-de-conflitos-de-estoque-saldo-negativo)
19. [Histórico, Rastreabilidade e Exportação de Movimentações em PDF e CSV](#19-histórico-rastreabilidade-e-exportação-de-movimentações-em-pdf-e-csv)
20. [Instalação em Novos Computadores (Windows 10/11 e Windows 7) e Celulares (Android)](#20-instalação-em-novos-computadores-windows-1011-e-windows-7-e-celulares-android)
21. [Perguntas Frequentes e Solução de Problemas](#21-perguntas-frequentes-e-solução-de-problemas)

---

## 1. Visão Geral do Sistema

O **Estoque Luxpryme** é o software oficial de controle de estoque industrial da Luxpryme, desenvolvido para suportar desde laboratórios eletrônicos de precisão até linhas automatizadas de montagem SMD, soldagem PTH, montagem de luminárias e almoxarifado fabril.

### Principais Destaques da Versão 2.0.0:
* **Grupos de Produtos / Placas (Relação N:N e Sequência Produtiva):** Agrupe diferentes estágios de uma mesma placa (ex: *PCI Virgem*, *SMD*, *PTH*, *Revisão*, *Pronta*) ou PCIs compartilhadas entre várias placas. Os grupos abrem recolhidos em formato compacto com **borda azul claro** para fácil separação visual — mudando automaticamente para **borda vermelha de alerta** quando ficam abaixo do estoque mínimo. Suporta ordenação por arrastar e soltar (`1º`, `2º`, `3º`...), estoque mínimo, sugestão de compra, filtro de estoque baixo e relatórios detalhados em PDF/CSV.
* **Divisão de Estoque por Categorias (Globais e Particulares) e Transferência Interna:** Separe o saldo total de um mesmo item entre suas categorias (ex: `500 un` em *Revisar* + `500 un` em *Componente PTH*), inclusive criando **categorias particulares dentro do próprio item** que não poluem a barra global (uma categoria só aparece na barra global quando utilizada em mais de um item). Permite também vincular cada categoria fracionada a grupos distintos e transferir unidades entre categorias do mesmo item.
* **Insumos (BOM) e Relatório de Necessidade Inteligente com Substitutos:** Cadastre os insumos opcionais necessários para fabricar cada item e emita **Relatórios de Necessidade** em PDF/CSV. Na aba **Grupos**, o relatório pré-seleciona automaticamente os produtos elegíveis, herda o saldo da **posição anterior (`N-1`)** para montar a posição atual (`N`), mostra **Necessário / Em Estoque / Falta** e permite vincular **insumos substitutos** com cálculo inteligente que reserva primeiro a demanda principal do substituto e empresta apenas a sobra real.
* **PINs Multi-Setor:** Cada operador pode ser autorizado em **um único setor**, em **múltiplos setores selecionados** (ex: *Eletrônica + Manutenção*) ou como **Mestre (Todos os Setores)**.
* **Relatório de Setor com Filtro por Categorias:** Selecione uma ou várias categorias específicas para imprimir ou exportar em PDF/CSV somente o que interessa.
* **Suporte Completo a Windows 7 (Versão Web Local) + Navegação Horizontal Aprimorada:** Pacote dedicado para Windows 7 com inicializador em 1 clique e **setas laterais `<` / `>`** nas barras horizontais de setores e categorias, além de rolagem horizontal com a rodinha do mouse no Windows Desktop e layout responsivo revisado no Android.
* **Cliques Rápidos Seguros (`+` / `-`) e Avisos Inteligentes:** Sequências rápidas de ajuste acumulam com 100% de precisão no saldo e no histórico, enquanto os avisos na parte inferior possuem botão `×` para fechar manualmente, saída automática e substituição fluida em cliques consecutivos.
* **Resposta Instantânea (Zero-Latency UI 0ms):** Todas as operações acontecem instantaneamente na memória/disco e sincronizam em segundo plano com o Supabase.

---

## 2. Arquitetura Local-First Zero-Latency (0ms)

Na versão 2.0.0, o Estoque Luxpryme opera sob uma arquitetura **Local-First com Latência Zero**, garantindo máxima fluidez no chão de fábrica mesmo em máquinas modestas ou redes instáveis:

### Princípios de Funcionamento:
1. **Mutação Local Imediata (0ms):**
   * Todas as ações — cadastro, edição, duplicação de estoque, divisão de categorias, grupos, reordenação, insumos (BOM), substitutos, arquivamento, ajustes `+1`/`-1`, baixa no carrinho, setores e PINs — são aplicadas imediatamente em memória e persistidas no cache local.
   * A interface responde sem telas de carregamento bloqueantes.
2. **Sincronização Desacoplada (Background Workers):**
   * As chamadas de rede com a nuvem (Supabase / PostgreSQL) são executadas de forma assíncrona em segundo plano, reconciliando identificadores e atualizando todos os dispositivos conectados.
3. **Validação Instantânea de Credenciais:**
   * A verificação dos PINs de 4 dígitos ocorre diretamente contra o cache local em memória em menos de **0,01ms**, atribuindo com precisão o nome do operador responsável no histórico.
4. **Resiliência Total contra Quedas de Rede:**
   * Caso a conexão falhe ou oscile, as alterações ficam salvas na **Fila de Sincronização Offline** e são enviadas automaticamente assim que a internet retornar.

---

## 3. Arquitetura de Setores: Estoque Compartilhado vs Estoques Separados (Duplicar Estoque)

Para organizar estoques de grande porte e segmentar responsabilidades por setor da fábrica, o sistema adota a separação por **Setores**.

### 3.1. Os Setores Padrão:

| Setor | Cor Visual | Descrição e Finalidade |
| :--- | :--- | :--- |
| **Eletrônica** | 🔵 Azul | Componentes SMD, componentes PTH, circuitos integrados, PCBs virgens e placas montadas/testadas. Setor exclusivo do laboratório eletrônico. |
| **Produção** | 🟢 Verde | Componentes mecânicos, carcaças plásticas, lentes, parafusos, baterias, chicotes e insumos usados na montagem do produto final de iluminação. |
| **Outros** | ⚪ Cinza Slate | Insumos gerais de fábrica, manutenção predial, hidráulica, civil, limpeza e ferramentas de apoio. |

### 3.2. Modo 1 — Estoque Compartilhado entre Setores
Se um produto é **armazenado em um único local mas utilizado por mais de um setor**, ele pode ter mais de um setor marcado dentro do mesmo cadastro (via `Editar item` ou `Mover Setor`). Nesse caso, todos os setores marcados visualizam e movimentam o mesmo estoque compartilhado.

### 3.3. Modo 2 — Estoques Separados por Setor (`Duplicar estoque`)
Quando um produto está em um setor (por exemplo, *Eletrônica*) e você deseja manter um **segundo estoque físico separado do mesmo produto em outro setor** (por exemplo, *Produção*):
1. No card do produto, abra o menu de opções (`⋮`) e clique em **`Duplicar estoque`**.
2. Na janela **Duplicar Estoque em Outro Setor**:
   - **Selecione o Setor para o Novo Estoque** (apenas setores onde o produto ainda não possui estoque ficam disponíveis).
   - **Informe a Quantidade Inicial neste Setor** (na unidade de medida configurada).
   - **Informe a Localização Física neste Setor** (opcional, ex: *Bancada Montagem 2*).
3. Confirme com seu **PIN de 4 dígitos**.
4. **Como o sistema exibe os estoques separados:**
   - **Na aba de cada setor:** Mostra apenas o estoque daquele setor específico.
   - **Na aba `Todas`:** Consolida os estoques separados do mesmo produto em **1 único card**, exibindo a **Soma Total dos Estoques** e chips coloridos detalhando quanto há em cada setor (`Eletrônica: 25 un` • `Produção: 15 un`).
   - Ao clicar em `+`, `-`, `Pegar...` ou `Editar` na aba **`Todas`** em um card consolidado, o aplicativo pergunta em 1 clique qual dos estoques setoriais você deseja movimentar ou editar.

---

## 4. Controle de Acesso e Hierarquia de PINs Multi-Setor

O sistema protege o estoque definindo alçadas de autorização através de **PINs numéricos de 4 dígitos** individuais por funcionário ou bancada. Na versão 2.0.0, um mesmo operador pode possuir autorização em **vários setores simultaneamente**:

```mermaid
flowchart TD
    A["PIN Mestre (Supervisor Geral)"] --> B["Acesso a Todos os Setores da Fábrica"]
    A --> C["Adiciona / Renomeia / Exclui Setores"]
    A --> D["Cria, Edita e Gerencia PINs Multi-Setor"]
    A --> E["Edita / Duplica Estoque / Arquiva / Exclui Produtos"]
    A --> F["Resolve Conflitos de Saldo Negativo"]
    A --> G["Adiciona (+ Itens) ou Remove (- Itens) em Lote"]
    
    H["PIN Setorial Único (ex: Eletrônica)"] --> I["Autorizado APENAS para itens de Eletrônica"]
    J["PIN Multi-Setor (ex: Eletrônica + Manutenção)"] --> K["Autorizado para itens de qualquer um dos setores selecionados"]
```

### Regras de Permissão e Auditoria:
1. **PIN Mestre (Todos os Setores):**
   - Autorização irrestrita para movimentar, editar, duplicar, arquivar ou gerenciar qualquer item, grupo ou insumo do catálogo.
   - Único autorizado a adicionar, renomear ou excluir Setores, resolver conflitos de saldo negativo e executar as funções de lote `+ Itens` e `- Itens`.
2. **PIN Setorial Único ou Multi-Setor:**
   - O administrador pode marcar **1 ou mais setores específicos** ao cadastrar ou editar um operador (ex: *Eletrônica* + *Produção* + *Manutenção*).
   - O operador consegue movimentar e gerenciar itens pertencentes a qualquer um dos seus setores autorizados; tentativas em setores não autorizados são bloqueadas automaticamente.
3. **Atribuição Exata no Histórico:**
   - Toda operação autenticada por PIN grava exclusivamente o nome e o(s) setor(es) do colaborador titular daquele PIN.
   - Ajustes unitários rápidos de bancada (`+1` e `-1`) que não exigem PIN são registrados de forma neutra (`Ajuste Direto (+/-)`), evitando atribuições incorretas.

---

## 5. Interface do Usuário: Windows 10/11, Windows 7 (Web Local) e Android

O aplicativo foi otimizado para proporcionar a melhor ergonomia em todos os dispositivos da fábrica:

### Versão Computador Nativo (Windows 10 / 11 Desktop):
* Cabeçalho completo com a versão `v2.0.0`, atalhos diretos para **Grupos**, **Carrinho**, **Relatório**, **Arquivados**, **Histórico**, **Lixeira**, **Sincronizar** e **Logout**.
* **Rolagem Horizontal com Rodinha do Mouse:** Ao posicionar o cursor sobre a barra de setores ou a barra de categorias e girar a rodinha do mouse, a barra desliza horizontalmente de forma suave.
* Cards responsivos com quebra automática de tags (`Wrap`), evitando que categorias múltiplas escapem para fora da caixa.

### Versão Windows 7 (Web Local via Navegador):
* Interface idêntica à versão Desktop, rodando localmente no Google Chrome ou Microsoft Edge (compatível com **Windows 7, Windows 10 e Windows 11**).
* **Setas Laterais de Navegação Horizontal (`<` e `>`):** Exclusivamente na versão Web/Windows 7, todas as barras com rolagem horizontal (Setores, Categorias, Subcategorias e filtros) exibem **botões de seta à esquerda e à direita** para deslocamento manual por clique, garantindo navegação completa mesmo em computadores onde a rodinha do mouse ou teclado não rolam horizontalmente.

### Versão Celular / Coletor (Android):
* **Layout Mobile Revisado:** Todos os diálogos (Cadastro, Categorias, Troca de Categoria, Setores, `+ Itens`, Grupos, Relatório de Necessidade e Painel Admin) foram adaptados para telas estreitas sem cortes de texto ou sobreposição.
* **Acesso às Categorias no Mobile:** Para abrir rapidamente as categorias vinculadas ao setor atual, mantenha pressionado (**toque longo**) o chip do setor selecionado ou utilize o menu de ações.
* **Menu de Ações Flutuante (Canto Inferior Direito):** Centraliza todas as ferramentas essenciais (`+ Carrinho`, `Grupos de Produtos`, `Relatório de Necessidade`, `+ Itens`, `- Itens`, `Novo Item`, `Categorias de Estoque`, `Trocar Categoria`, `Gerenciar Setores`, `Relatório de Setor`, `Biblioteca`, `Arquivados`, `Lixeira` e `Sobre v2.0.0`).

---

## 6. Como Navegar, Buscar Produtos (Melhor Coincidência Fluida) e Filtrar

### 6.1. Busca Inteligente com Espera de Digitação e Melhor Coincidência
* **Espera Você Terminar de Escrever (*Debounce* Inteligente):** Enquanto você digita, a lista não trava nem pula a cada letra. Ao terminar de digitar (ou pressionar `Enter`), o sistema retorna os resultados ordenados por relevância em menos de 2 milissegundos.
* **Frase Exata e Pares Consecutivos no Topo:** Buscas compostas como `placa eletronica slim ac` trazem exatamente as correspondências mais fiéis nas primeiras posições.
* **Precisão em Siglas Curtas e Busca por Código:** Siglas de 1 ou 2 letras (`ac`, `dc`, `ir`, `uv`, `v2`) respeitam limites de palavra; buscas por **Código Interno** ou **P/N** têm prioridade máxima; acentos e cedilhas são ignorados automaticamente.

### 6.2. Filtro Rápido por Setores, Categorias e Ordenação
* **Barra de Setores:** Selecione **Todas** (visão consolidada) ou um setor específico (*Eletrônica*, *Produção*, *Outros* ou customizados).
* **Barra de Categorias Contextual:** Mostra exclusivamente as categorias ativas do setor selecionado (ocultando categorias particulares que pertençam a apenas 1 item).
* **Ordenação Dinâmica:** Quando a busca está vazia, ordene por *Melhor Coincidência*, *Nome (A - Z / Z - A)*, *Menor / Maior Estoque* ou *Último Modificado*.

---

## 7. Gestão de Categorias, Divisão de Estoque por Categorias e Transferência Interna

As categorias técnicas organizam as famílias de componentes e, a partir da versão 2.0.0, também permitem **fracionar o estoque de um mesmo produto** entre múltiplos estados ou categorias.

### 7.1. Categorias Globais vs Categorias Particulares do Item
* **Categorias Globais:** Criadas em **Categorias de Estoque** (ou vinculadas a mais de um produto) e exibidas na barra horizontal de filtros do setor.
* **Categorias Particulares (Dentro do Item):** Ao editar um item ou dividir seu estoque, você pode criar uma categoria particular diretamente dentro daquele produto (por exemplo, um estado específico de revisão usado só naquela placa).
  - **Regra de Visibilidade Automática:** Uma categoria criada dentro de um item **não aparece na barra global de categorias** enquanto for usada apenas por aquele produto. Caso essa mesma categoria passe a ser utilizada em **mais de 1 item**, ela passa automaticamente a aparecer junto com as demais categorias do setor.

### 7.2. Dividir o Estoque de um Item Entre Categorias
Quando você tem, por exemplo, **1000 unidades** de uma placa ou componente e precisa controlar separadamente quanto está em cada estado (ex: `500 un` em *Revisar* e `500 un` em *Componente PTH*):
1. Abra **Editar item** (ou a opção **Dividir / Gerenciar Categorias** no menu `⋮` do card).
2. Ative a **Divisão de Estoque por Categorias**.
3. Adicione categorias globais existentes ou digite o nome de uma **nova categoria particular do item**.
4. Informe a quantidade pertencente a cada categoria. O sistema calcula e exibe automaticamente a **quantidade total do item** (soma de todas as categorias).
5. **Como funciona na prática:**
   - No card do item, aparece o **total consolidado** e os marcadores detalhando a quantidade em cada categoria.
   - Ao clicar em **`+`**, **`-`** ou **`Pegar...`** em um item com estoque dividido em mais de uma categoria, o sistema abre um seletor rápido perguntando **em qual categoria** você deseja adicionar ou retirar unidades.

### 7.3. Transferir Unidades Entre Categorias do Mesmo Item
Para mover peças de um estado para outro dentro do mesmo produto (ex: transferir placas de *Revisar* para *Placa Pronta*):
1. No menu `⋮` do produto com estoque dividido, clique em **`Transferir entre categorias`** (ou no botão de transferência dentro do detalhe de categorias).
2. Escolha a **Categoria de Origem**, a **Categoria de Destino** e a **Quantidade**.
3. **Regra de PIN na Transferência:**
   - Ajustes unitários rápidos (`+1` / `-1` entre categorias) funcionam de forma ágil **sem exigir PIN**.
   - Transferências de **quantidades maiores** exigem confirmação por **PIN de 4 dígitos** para manter a rastreabilidade e segurança no histórico.

### 7.4. Criar, Renomear, Excluir e Trocar Categoria de Produtos em Lote
* **Criar / Renomear / Excluir:** Em **Categorias de Estoque**, crie novas categorias por setor, renomeie em 0ms (atualizando todos os produtos vinculados) ou exclua uma categoria mesmo com itens associados (os produtos continuam no estoque, apenas desvinculados da categoria removida).
* **Trocar Categoria em Lote (`⇄ Trocar Produtos de Categoria`):** Selecione uma categoria de origem, uma categoria de destino, marque os produtos desejados (ou clique em **Todos**) e transfira todos de uma só vez.

---

## 8. Grupos de Produtos / Placas (Relação N:N, Posições e Alerta Visual)

A aba **Grupos** foi criada para consolidar diferentes estados de uma mesma placa ou família produtiva (por exemplo: *PCI Virgem*, *Placa só SMD*, *Placa PTH*, *Placa em Revisão* e *Placa Pronta*) em um único painel, permitindo saber de imediato **quantas unidades potenciais existem no grupo**.

### 8.1. Visual dos Cards de Grupo (Borda Azul Claro e Alerta Vermelho)
* **Sempre Recolhidos (Compactos):** Ao abrir a tela de **Grupos**, todos os grupos aparecem recolhidos em altura compacta para facilitar a leitura rápida de dezenas de placas. Clique no cabeçalho ou na **seta à direita (`⌄`)** para expandir e visualizar os itens internos.
* **Borda Azul Claro vs Borda Vermelha:**
  - Cada grupo possui uma **borda azul claro** bem definida para distinguir facilmente onde termina um grupo e começa o próximo.
  - Quando o saldo total do grupo fica **abaixo do Estoque Mínimo** configurado, a borda transforma-se automaticamente em **vermelho de alerta** (junto com o destaque vermelho no cabeçalho), chamando atenção imediata para reposição.
* **Cor do Setor:** O ícone e o estilo do grupo acompanham automaticamente a cor do setor ao qual pertencem.

### 8.2. Relação N:N e Vínculo por Categoria Específica
* **Um Item em Vários Grupos (N:N):** Uma mesma PCI ou componente base que serve para mais de uma placa pode ser adicionada a vários grupos simultaneamente (com selo indicativo de compartilhamento).
* **Vínculo de Categoria Específica do Item:** Quando um produto possui estoque dividido por categorias (ou duplicado entre categorias dentro do setor), ao adicioná-lo a um grupo você pode escolher **qual categoria específica** daquele item pertence àquele grupo. Assim, é possível colocar uma categoria em um grupo e outra categoria em outro grupo sem que o sistema conte todo o saldo do item nos dois grupos ao mesmo tempo.

### 8.3. Posições (`1º`, `2º`, `3º`...) e Reordenação por Arrastar e Soltar
Dentro de um grupo, a **ordem dos itens importa** (o item de cima é o primeiro estágio `1º` e o de baixo é o último estágio):
* Cada linha exibe o selo numérico da posição (`1º`, `2º`, `3º`...).
* **Arrastar e Soltar (*Drag-and-Drop*):** Clique e segure sobre a linha do item (ou pela alça de arraste à esquerda) e solte na posição desejada para reordenar — funcionando tanto no **Windows / Web** (com o mouse) quanto no **Android** (toque).
* **Botões Rápidos `↑` e `↓`:** Também disponíveis em cada item expandido para subir ou descer 1 posição com um clique.

### 8.4. Estoque Mínimo, Sugestão de Compra, Filtro de Estoque Baixo e Exclusão do Relatório de Necessidade
* **Configurar Mínimo e Compra Sugerida:** Ao criar ou editar um grupo, defina o **Estoque Mínimo do Grupo** e a **Quantidade Sugerida de Compra**.
* **Filtro "Estoque Baixo" na Aba Grupos:** Utilize o chip de filtro de estoque baixo no topo da aba Grupos para listar imediatamente apenas os grupos/itens abaixo do estoque mínimo, sem precisar gerar um relatório.
* **Deixar Produto Fora do Relatório de Necessidade:** Dentro do grupo expandido, cada produto possui um **botão de alternância** para marcar se aquele item deve entrar ou ficar **fora do Relatório de Necessidade** (útil, por exemplo, para estágios já finalizados ou intermediários que não serão montados).

---

## 9. Insumos (BOM) e Relatório de Necessidade Inteligente com Substitutos

O módulo de **Insumos (BOM — Bill of Materials)** é totalmente opcional e informativo (não dá baixa automática no estoque), ideal para planejar compras e separação de componentes antes da montagem.

### 9.1. Cadastrar Insumos, Substitutos Gerais e Substitutos Específicos
1. **Substitutos Gerais de um Componente (Vale para Todos os Produtos):**
   - Quando um componente tem um equivalente universal (por exemplo, um resistor de precisão maior que sempre pode substituir o padrão em qualquer placa), acesse o menu **`⋮ -> Substitutos Gerais`** no card do próprio componente (ou abra **Editar item -> Substitutos Gerais deste Componente**).
   - Pesquise por nome ou código e marque os componentes substitutos desejados. O card do componente exibirá o selo **`Subst. Gerais: N`** (clicável para edição rápida).
   - Esses substitutos entram **automaticamente** no Relatório de Necessidade de **todos os produtos** que utilizem esse componente como insumo, sem precisar configurá-los produto por produto.
2. **Insumos (BOM) e Substitutos Específicos de um Produto:**
   - Abra **Editar item** (ou **Insumos / Lista de Materiais** no menu `⋮` do card do produto).
   - Pesquise os outros itens do estoque (por nome ou código) que servem como **insumos** para fabricar aquele produto e informe a **quantidade por 1 unidade produzida** e a **Obs. / Posição** (opcional).
   - **Substitutos Específicos deste Produto (Opcional):** Logo abaixo de cada insumo selecionado, os eventuais **Substitutos Gerais** herdados do componente já aparecem indicados como `Geral: ...`; clique em **`+ Substituto neste produto`** se quiser adicionar substitutos válidos **exclusivamente para aquele produto** (não vazam para outras placas).
   - Clique em **Salvar Insumos**.

### 9.2. Gerar Relatório de Necessidade (Modo Geral vs Modo Grupos)
1. **Pelo Inventário Geral:** Abra **Relatório de Necessidade** no menu superior/flutuante, selecione os produtos que vai produzir, informe as quantidades e visualize a tabela consolidada de todos os insumos necessários.
2. **Pela Aba Grupos (Modo Inteligente de Produção):**
   - Ao abrir **Relatório de Necessidade** estando na aba **Grupos**, o sistema **seleciona automaticamente todos os produtos cadastrados nos grupos** que não estejam marcados como "fora do relatório de necessidade".
   - **Fluxo Linear Cumulativo Entre Estágios:** Como os processos dentro de um grupo são lineares (um estágio alimenta o seguinte), o relatório propaga automaticamente a quantidade a montar ao longo de todos os estágios incluídos e soma o saldo já existente em cada etapa intermediária.
     > *Exemplos:* Se a posição **`1º`** (fora do relatório) tem `100` unidades e a posição **`2º`** (incluída) tem `0`, o relatório pré-seleciona automaticamente **`100`** para montar na **`2º`** e **`100`** na **`3º`**. Se a posição **`2º`** já tiver `50` em estoque, a **`2º`** fica com **`100`** e a **`3º`** acumula automaticamente **`150`** (`100` recém-montadas + `50` já disponíveis). Caso um estágio intermediário esteja marcado como "fora do relatório", ele não é montado agora e repassa apenas seu saldo atual ao estágio seguinte.
   - Você continua com total liberdade para **alterar manualmente qualquer quantidade**, **desmarcar produtos** que não vai montar ou **marcar produtos com estoque zerado** informando a quantidade desejada.
   - Na tabela de insumos, o Modo Grupos exibe para cada componente: **Necessário**, **Em Estoque** e **Falta** (quanto precisa comprar/repor).

### 9.3. Insumos Substitutos (Gerais e por Produto) e Alocação Inteligente de Sobra
O sistema combina os **Substitutos Gerais** (cadastrados diretamente no componente) com os **Substitutos Específicos** (cadastrados nos insumos de cada produto):
1. **Alcance Claro (`[Geral]` vs `[p/ Produto]`):** Substitutos gerais valem automaticamente para todas as placas que utilizam o componente principal (identificados como **`Subst. (Geral)`**). Já um substituto específico cadastrado apenas na *Placa A* é utilizado **exclusivamente** para cobrir a demanda da *Placa A* (sem nunca vazar para a *Placa B*), enquanto o estoque principal é priorizado primeiro para as placas sem substitutos.
2. **Insumo Principal Separado do Campo `Com Substituto`:** As colunas **`Estoque`** e **`Falta / Status`** exibem **exclusivamente o saldo e a falta do insumo principal** — assim, caso você deseje produzir usando somente o componente principal, já sabe exatamente quanto precisa comprar. Quando existem substitutos autorizados (gerais ou específicos), o saldo somado e a eventual falta restante aparecem em um **campo/coluna separado (`Com Substituto`)** na prévia, no PDF e no CSV.
3. **Regra de Prioridade como Principal (Sem Dupla Contagem):** Se um insumo substituto **também está cadastrado como insumo principal** de alguma placa no mesmo relatório, o sistema primeiro separa toda a quantidade necessária para atender à sua demanda como principal e utiliza como substituto do outro item **apenas a quantidade sobrante**.
   > *Exemplo prático:* Suponha que o insumo principal seja o **Resistor 1M 5%** (necessário: `2000`, em estoque: `1000`) com substituto **Resistor 1M 1%** (em estoque: `1500`), mas o **Resistor 1M 1%** também seja exigido como principal na mesma montagem (`600` unidades). O sistema reserva primeiro os `600` principais do `1%` e usa apenas os **`900` restantes** como substituto do `5%` (`1000 + 900 = 1900`), apontando com exatidão que ainda faltam **`100` unidades** do `5%`.
4. **Personalizar Campos / Colunas do Relatório:** Na aba **2. Insumos Necessários**, utilize a barra **`Campos no relatório:`** para ativar ou desativar em 1 clique qualquer informação na prévia, no PDF e no CSV: **`Cód. Int.`**, **`Obs. / Posição`** (ex: `R1-R4`, `C1, C4`), **`Onde é usado`**, **`Substitutos`**, **`Localização`**, **`Estoque`** e **`Falta / Status`**. Por exemplo, desmarcando *Onde é usado* e *Substitutos*, a coluna do insumo exibe apenas o nome limpo do componente.
5. Ao final, exporte o Relatório de Necessidade completo (ou enxuto, conforme os campos escolhidos) em **`Exportar PDF`**, **`Imprimir`** ou **`Salvar / Copiar CSV`**.

---

## 10. Gestão em Lote de Setores (+ Itens e - Itens)

Disponível no menu flutuante inferior direito, permite adicionar ou remover múltiplos produtos de um setor rapidamente:

### 10.1. Adicionar em Lote (`+ Itens`)
1. Abra o menu inferior direito e clique em **`+ Itens`**.
2. Selecione o **Setor de Destino** (ex: *Produção*).
3. Escolha o **Modo de Adição**:
   - **`Duplicar estoque (estoque separado)`** *(Padrão)*: Cria um segundo estoque independente (iniciando com saldo `0`) no setor de destino.
   - **`Compartilhar mesmo estoque`**: Vincula o setor de destino ao mesmo estoque já existente do produto.
4. Pesquise e marque os itens desejados (o contador em círculo azul mostra quantos itens estão selecionados e a lista não perde a posição após cada seleção).
5. Clique em **Adicionar ao Setor** e autorize com o **PIN Mestre**.

### 10.2. Remover em Lote (`- Itens`)
1. Abra o menu inferior direito e clique em **`- Itens`**.
2. Selecione o Setor, marque os produtos a desvincular e confirme com o **PIN Mestre**.

---

## 11. Movimentação de Estoque, Cliques Rápidos, Avisos Inteligentes e Carrinho

O sistema oferece três modos ágeis de movimentação com respeito automático à unidade de medida do item (`un`, `kg`, `g`, `m`, `cm`, `L`, `mL`):

### Modo A: Ajuste Unitário Instantâneo (`+` / `-`) com Proteção a Cliques Rápidos
* Toque nos botões **`+`** ou **`-`** no card do produto para adicionar ou retirar 1 unidade/medida em 0ms.
* **Cliques Muito Rápidos Garantidos:** Mesmo clicando rapidamente várias vezes seguidas em `+` ou `-`, cada clique é contabilizado com exatidão tanto no saldo final do estoque quanto no histórico, sem pular unidades.
* **Avisos Flutuantes (Toasts) Inteligentes:** O aviso na base da tela possui um botão **`×`** para fechar imediatamente se desejar e também desaparece automaticamente. Durante várias movimentações rápidas em sequência, o aviso acompanha o ritmo dos cliques (substituindo o aviso anterior instantaneamente sem acumular fila) e permanece o tempo normal somente no último movimento.

### Modo B: `+ Carrinho (Adicionar Produtos)` — Seleção Rápida em Lote
1. Acesse pelo menu inferior direito (`+ Carrinho`) ou dentro do Carrinho (`+ Produtos`).
2. Escolha o **Setor** e o tipo de operação (**Retirar / Saída** ou **Repor / Entrada**).
3. Pesquise os itens e informe a quantidade diretamente no campo à direita de cada linha.
4. Clique em **`Adicionar ao Carrinho`** para enviar todos os produtos selecionados de uma vez.

### Modo C: Carrinho de Separação (Requisições em Lote e Baixa com PIN)
1. Adicione itens pelo botão **`Pegar...`** no card do produto ou pelo **`+ Carrinho`**.
2. Abra o **Carrinho** no topo da tela, adicione uma **Observação Opcional** (ex: *"Linha 2 - Ordem de Produção #840"*) e clique em **`Finalizar com PIN`**.
3. Digite o **PIN de 4 dígitos** do operador autorizado para o setor dos itens.

---

## 12. Cadastro, Edição, Unidades de Medida (Unidade, Peso, Metro, Volume) e Lixeira

### 12.1. Cadastrar ou Editar um Produto e Escolher Como Contar
1. Clique em **Novo Item** no menu inferior direito (ou **Editar item** no menu `⋮` de qualquer card).
2. Preencha **Nome**, **Código Interno**, **P/N**, **Setor(es)**, **Categorias** e **Sub-categorias**.
3. **Escolha a Unidade de Medida:**
   - **Unidade (`un`)**
   - **Peso:** Quilogramas (`kg`) ou Gramas (`g`)
   - **Metro:** Metros (`m`) ou Centímetros (`cm`)
   - **Volume:** Litros (`L`) ou Mililitros (`mL`)
4. Informe **Estoque Inicial/Atual**, **Estoque Mínimo**, **Localização Física**, **Divisão por Categorias** (opcional), **Insumos/BOM** (opcional) e **Observações**.
5. Salve confirmando com seu PIN.

### 12.2. Lixeira de Produtos e Restauração
* Produtos excluídos ficam preservados na **Lixeira de Produtos** e podem ser restaurados a qualquer momento com confirmação de PIN.

---

## 13. Produtos Arquivados (Itens Fora de Uso com Saldo em Estoque)

A seção **Arquivados** mantém separados os produtos que ainda existem fisicamente no almoxarifado mas não são mais utilizados nas linhas atuais:
* **Como Arquivar:** No menu `⋮` do card, clique em **Arquivar item** e confirme com PIN.
* **Divisão por Setor e Edição Completa:** Os arquivados ficam organizados por setor e permitem editar saldo, unidade, categorias, localização ou desarquivar (`Desarquivar item`) quando necessário.

---

## 14. Relatório Completo de Setor (por Categorias), Arquivados e Grupos (PDF e CSV)

### 14.1. Relatório de Setor (com Filtro por Uma ou Mais Categorias) e Arquivados
1. Clique no botão de **Relatório** na barra superior (ou **Relatório de Setor** no menu flutuante).
2. **Escolha o Setor:** Selecione um setor específico ou *Todos os Setores* (que consolida e soma estoques duplicados).
3. **Filtro por Categorias e Estoque Positivo (Opcional):** Marque **uma ou mais categorias** específicas do setor para emitir um relatório enxuto apenas daqueles itens, e ative o filtro **`Somente com estoque (> 0)`** quando quiser listar apenas os produtos com saldo disponível (ocultando os zerados).
4. **Ordenação:** Escolha entre **Por Código Interno** (ordem numérica natural) ou **Alfabético por Nome (A - Z)**.
5. **Saída:** Utilize **`Exportar PDF`** (abre *"Salvar como..."* no Windows e abre o PDF automaticamente; no Android abre a gaveta nativa de salvamento/compartilhamento), **`Imprimir`** ou **`Salvar / Copiar CSV`**.

### 14.2. Relatório Detalhado de Grupos (PDF e CSV)
* Disponível na tela de **Grupos**, lista cada grupo e os itens que o compõem com seus respectivos saldos e categorias vinculadas.
* Inclui a opção de filtrar **apenas grupos abaixo do estoque mínimo**, exibindo a coluna de **Quantidade Sugerida de Compra** pronta para o setor de compras.

---

## 15. Gerenciamento e Edição de Setores Dinâmicos

Com o **PIN Mestre**, acesse **Gerenciar Setores** para criar novos setores (com nome, descrição, cor e ícone), **renomear setores existentes** (atualizando todo o sistema em 0ms) ou remover setores que não são mais utilizados.

---

## 16. Painel do Administrador e Gestão de Funcionários / PINs Multi-Setor

Disponível no computador para o administrador autenticado (`tomibr20@gmail.com`):
* **Cadastrar Novo Operador / PIN:** Informe o nome do colaborador, o PIN numérico exclusivo de 4 dígitos e marque **Mestre (Todos os Setores)** ou **um ou vários setores específicos** (ex: *Eletrônica* + *Manutenção*).
* **Editar Operador:** Clique no ícone de **lápis (Editar)** para alterar o nome, o PIN ou adicionar/remover setores autorizados em 0ms, sincronizando automaticamente com o Supabase.
* **Revogar PIN:** Clique no ícone de lixeira ao lado do operador.

---

## 17. Operação 100% Offline-First e Sincronização Completa com o Supabase

* **Trabalho Sem Internet:** Todo o catálogo, categorias, setores, grupos, divisão por categorias, insumos (BOM), substitutos, arquivados e PINs ficam armazenados localmente. O sistema abre em 0ms mesmo sem Wi-Fi.
* **Sincronizar (`Atualizar`):** Envia todas as operações pendentes da fila offline com segurança e baixa as alterações mais recentes feitas em outros dispositivos da fábrica.

---

## 18. Detecção e Resolução de Conflitos de Estoque (Saldo Negativo)

Caso dois aparelhos offline retirem unidades do mesmo item simultaneamente resultando em saldo negativo após a sincronização, um banner vermelho alerta no topo da tela com 4 ações (protegidas por PIN Mestre):
1. **Zerar Saldo (0)**
2. **Informar Saldo Real** contado fisicamente na prateleira
3. **Estornar Déficit**
4. **Dispensar Notificação**

---

## 19. Histórico, Rastreabilidade e Exportação de Movimentações em PDF e CSV

Na tela de **Histórico & Relatórios**:
* **Pré-Filtro Automático pelo Setor Atual:** Ao abrir o histórico estando dentro de um setor específico (ex.: *Eletrônica*), a lista já abre filtrada mostrando as movimentações daquele setor; você pode alternar para outro setor ou para *Todos os Setores* diretamente na barra de setores no topo.
* **Filtros Avançados:** Filtre por setor, palavra-chave, origem (*Carrinho*, *Ajuste Direto*, *Transferência de Categoria*), operador (titular do PIN), período/data específica, categoria e tipo de movimento.
* **Agrupamento Inteligente:** Ajustes unitários consecutivos feitos no mesmo momento são condensados em um cartão expansível (*"Ver todos"*).
* **Exportação:** Clique em **Gerar Relatório** e escolha **`Exportar PDF`** ou **`Copiar CSV`**.

---

## 20. Instalação em Novos Computadores (Windows 10/11 e Windows 7) e Celulares (Android)

### 20.1. Instalação no Windows 10 / 11 (Nativo) — Arquivo `LuxprymeStock-Windows.zip`

> **Importante:** **Não** abra o `luxpryme_stock.exe` diretamente de dentro do `.zip`. Extraia primeiro toda a pasta para o disco.

1. Copie ou baixe o arquivo **`LuxprymeStock-Windows.zip`**.
2. Clique com o botão direito sobre o `.zip` e escolha **"Extrair Tudo..."** para uma pasta fixa (ex: `C:\LuxprymeStock`).
3. Abra a pasta extraída e dê dois cliques em **`luxpryme_stock.exe`** (ícone azul **"L"**).
   - Caso apareça o aviso do Windows Defender SmartScreen na primeira vez, clique em **"Mais informações"** -> **"Executar assim mesmo"**.
4. **Criar Atalho:** Clique com o botão direito em `luxpryme_stock.exe` -> **"Enviar para"** -> **"Área de trabalho (criar atalho)"** (ou fixe na Barra de Tarefas).
5. **Atualizar para nova versão:** Feche o aplicativo, extraia o novo `.zip` na mesma pasta substituindo os arquivos e abra normalmente (seus dados e sessão permanecem salvos).

---

### 20.2. Instalação no Windows 7 (também compatível com Windows 10/11) — Arquivo `LuxprymeStock-Win7.zip`

O pacote **`LuxprymeStock-Win7.zip`** traz a edição Web Local com servidor integrado e **setas laterais `<` / `>`** para rolagem horizontal de setores e categorias:

1. Copie o arquivo **`LuxprymeStock-Win7.zip`** para o computador.
2. Clique com o botão direito sobre o `.zip` e selecione **"Extrair Tudo..."** (por exemplo, para `C:\EstoqueLuxprymeWin7`).
3. Dentro da pasta extraída, dê dois cliques em **`Iniciar_Estoque_Luxpryme_Win7.bat`**.
4. O sistema iniciará automaticamente o servidor local e abrirá o **Estoque Luxpryme v2.0.0** no Google Chrome ou Microsoft Edge já conectado ao Supabase.
5. Mantenha a pequena janela do servidor minimizada enquanto estiver utilizando o sistema. Para encerrar, basta fechá-la.
6. **Atalho na Área de Trabalho:** Clique com o botão direito em `Iniciar_Estoque_Luxpryme_Win7.bat` -> **"Enviar para"** -> **"Área de trabalho (criar atalho)"**.

---

### 20.3. Instalação no Celular ou Coletor (Android) — Arquivo `app-release.apk`

1. Envie o arquivo **`app-release.apk`** para o aparelho (WhatsApp como documento, Google Drive, e-mail ou cabo USB).
2. No celular, toque sobre o arquivo **`app-release.apk`** (no WhatsApp ou em *Arquivos -> Downloads*).
3. Se o Android solicitar permissão para instalar apps desta fonte, toque em **"Configurações"**, ative **"Permitir desta fonte"**, volte e toque em **"Instalar"**.
4. Se o Google Play Protect exibir aviso (por ser aplicativo corporativo interno fora da Play Store), toque em **"Mais detalhes"** -> **"Instalar assim mesmo"**.
5. **Atualizar versão no Android:** Não precisa desinstalar o app antigo; basta abrir o novo `app-release.apk` e tocar em **"Atualizar"**.

---

## 21. Perguntas Frequentes e Solução de Problemas

### 1. "Por que uma categoria que criei dentro de um produto não aparece na barra superior de categorias?"
Isso é intencional! Categorias criadas particularmente dentro de um item ficam visíveis apenas naquele produto para não poluir a barra geral. Assim que essa mesma categoria for utilizada em **mais de um produto**, ela passa a aparecer automaticamente junto às categorias normais do setor.

### 2. "Como faço para que um grupo mostre alerta visual quando o estoque está baixo?"
Edite o grupo e preencha o campo **Estoque Mínimo** (e opcionalmente a **Quantidade Sugerida de Compra**). Enquanto o saldo estiver adequado, o card do grupo exibe **borda azul claro**; assim que ficar abaixo do mínimo, a borda e o cabeçalho ficam automaticamente em **vermelho de alerta**.

### 3. "Como funciona a quantidade automática no Relatório de Necessidade dentro dos Grupos?"
Nos grupos, a ordem de cima para baixo (`1º`, `2º`, `3º`...) representa o fluxo linear de montagem. Ao gerar o Relatório de Necessidade na aba Grupos, o saldo inicial propaga-se automaticamente pelos estágios seguintes incluídos no relatório, somando também o saldo já existente em etapas intermediárias (ex.: `100` na `1º` e `0` na `2º` gera `100` na `2º` e `100` na `3º`; se houver `50` na `2º`, gera `100` na `2º` e `150` na `3º`). Se algum estágio intermediário estiver marcado como fora do relatório, o estágio seguinte puxa apenas o saldo atual dele. Você pode editar qualquer número manualmente antes de gerar o PDF/CSV.

### 4. "Como adiciono um insumo substituto para um produto?"
Abra o menu `⋮` do produto desejado -> **Insumos / Lista de Materiais** (ou pelo botão **Gerenciar Insumos** dentro de *Editar item*), marque o insumo principal e clique em **`+ Substituto neste produto`** logo abaixo dele. Assim, o substituto vale exclusivamente para aquele produto — em outros produtos onde não for marcado, ele não será usado como substituto. No Relatório de Necessidade, o sistema soma o saldo principal com a sobra livre dos substitutos (reservando primeiro qualquer demanda principal do próprio substituto).

### 5. "No Windows 7 não consigo rolar a barra de categorias com o mouse — como faço?"
Na versão Windows 7 (`LuxprymeStock-Win7.zip`), use os **botões de seta `<` (esquerda) e `>` (direita)** posicionados nas extremidades das barras de setores e categorias para deslocar horizontalmente com um clique.

### 6. "Como dar acesso a mais de um setor para o mesmo operador?"
No **Painel do Administrador**, ao cadastrar ou editar um operador (ícone de lápis), marque todos os setores desejados na lista de autorização do PIN e salve.

---

*Estoque Luxpryme — Controle de Estoque Industrial de Alta Precisão (Versão 2.0.0).*
