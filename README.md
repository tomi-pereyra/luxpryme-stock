<div align="center">
  <img src="assets/icon/app_icon.png" width="128" height="128" alt="Logo Estoque Luxpryme" style="border-radius: 24px;" />
  <h1>Estoque Luxpryme</h1>
  <p><strong>Sistema Industrial de Controle de Almoxarifado, Grupos de Placas e Necessidade de Insumos</strong></p>
  <p>
    <b>Versão 2.0.0</b> • <b>Local-First Zero-Latency (0ms)</b> • <b>Grupos N:N &amp; Pipeline</b> • <b>Divisão por Categorias</b> • <b>BOM &amp; Relatório de Necessidade com Substitutos</b> • <b>PINs Multi-Setor</b>
  </p>
  <p>
    Desenvolvido e Administrado por <b>Tomas Pereyra</b> para <b>Luxpryme Indústria Eletrônica</b>
  </p>

  <p>
    <img src="https://img.shields.io/badge/Vers%C3%A3o-2.0.0-1976D2?style=flat-square" alt="Versão 2.0.0" />
    <img src="https://img.shields.io/badge/Plataformas-Windows%2010%2F11%20%7C%20Win7%20Web%20%7C%20Android-blue?style=flat-square" alt="Plataformas" />
    <img src="https://img.shields.io/badge/Flutter-3.47+-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
    <img src="https://img.shields.io/badge/Backend-Supabase%20Cloud-3ECF8E?style=flat-square&logo=supabase&logoColor=white" alt="Supabase" />
    <img src="https://img.shields.io/badge/Testes-73%20Aprovados-brightgreen?style=flat-square" alt="Testes" />
    <img src="https://img.shields.io/badge/Licen%C3%A7a-Propriet%C3%A1ria-red?style=flat-square" alt="Licença" />
  </p>
</div>

---

## 🎨 Identidade Visual Corporativa

O **Estoque Luxpryme** adota uma identidade visual sóbria, funcional e moderna, desenhada especificamente para ambientes industriais, galpões fabris e laboratórios eletrônicos:

* **Símbolo Oficial:** Quadrado com cantos arredondados em **Azul Luxpryme** (`#1976D2`) destacando a letra **"L"** em **branco puro** com proporção geométrica harmoniosa e excelente legibilidade.
* **Paleta de Cores Setorial:**
  * 🔵 **Azul Luxpryme (`#1976D2`):** Setor de Laboratório Eletrônico (SMD, PTH, PCBs, ICs) e cor mestra do sistema.
  * 🟢 **Verde Produção (`#16A34A`):** Setor de Produção Industrial (montagem mecânica, chicotes, baterias e luminárias).
  * ⚪ **Cinza Slate (`#64748B`):** Setor Outros (almoxarifado geral, manutenção fabril, civil e insumos de apoio).
  * 🟣 **Cores Customizadas:** Novos setores criados pela supervisão podem receber cores exclusivas (ex: Roxo para *Embalamento*, Laranja para *Preparação*).
* **Feedback de Estoque e Grupos:**
  * 🔵 **Borda Azul Claro (`#93C5FD`):** Destaque limpo que separa visualmente cada card de produto no estoque e cada grupo na aba Grupos.
  * 🟢 **Verde (`#16A34A`):** Estoque Saudável / Normal.
  * 🟡 **Âmbar (`#D97706`):** Estoque Baixo ou Insumo Principal Insuficiente (complementado por substituto).
  * 🔴 **Vermelho (`#DC2626`):** Estoque Esgotado, Grupo Abaixo do Mínimo (borda vermelha de alerta) ou Saldo Negativo.
* **Tipografia:** Família *Inter* para interface de alta densidade e *Montserrat* no símbolo corporativo.

---

## 🏭 Arquitetura por Setores e PINs Multi-Setor

Para suportar grandes volumes e segmentar responsabilidades entre áreas produtivas, o estoque é estruturado em **Setores** com controle de acesso por **PINs de 4 dígitos** (agora com suporte a **múltiplos setores por operador**):

```mermaid
flowchart TD
    A["PIN Mestre (Supervisor Geral)"] --> B["Acesso a Todos os Setores"]
    A --> C["Criação e Edição de Setores Dinâmicos"]
    A --> D["Gestão de Operadores e PINs Multi-Setor"]
    A --> E["Duplicação de Estoque e Gestão em Lote (+ Itens / - Itens)"]
    A --> F["Resolução de Conflitos de Saldo Negativo"]
    
    G["PIN Setorial Único (ex: Eletrônica)"] --> H["Movimenta apenas itens da Eletrônica"]
    I["PIN Multi-Setor (ex: Eletrônica + Manutenção)"] --> J["Movimenta itens de qualquer um dos setores atribuídos"]
```

* **Estoque Compartilhado vs Estoques Separados por Setor (`Duplicar estoque`):**
  * **Estoque Compartilhado:** Um produto pode ter mais de um setor marcado no mesmo registro quando é armazenado em um local e utilizado por mais de um setor.
  * **Estoques Separados por Setor:** Pelo botão **`Duplicar estoque`** no produto (ou pelo `+ Itens`), é possível criar um segundo estoque independente do mesmo produto em outro setor. Na aba **`Todas`**, os diferentes estoques do mesmo produto são consolidados em **1 único card** com a **soma total** e o detalhe de quanto há em cada setor.
* **Setores Dinâmicos Editáveis:** Novos setores industriais podem ser criados, **renomeados** ou editados a qualquer momento pelo supervisor com PIN Mestre diretamente pelo app.

---

## 🚀 Principais Recursos da Versão 2.0.0

### 1. Grupos de Produtos / Placas (Relação N:N e Pipeline de Estágios)
* **Agrupamento de Estados da Mesma Placa:** Reúna em um único grupo os diferentes estágios produtivos de uma placa (ex: *PCI Virgem*, *SMD Montada*, *PTH*, *Revisão*, *Placa Pronta*) para visualizar de imediato quantas unidades potenciais existem no grupo.
* **Relação N:N e Vínculo por Categoria:** Um mesmo componente ou PCI pode pertencer a mais de um grupo, e itens com estoque dividido por categoria podem vincular **cada categoria a um grupo diferente** sem duplicar a contagem.
* **Cards Compactos com Borda Azul Claro / Vermelha:** Os grupos abrem sempre **recolhidos** por padrão com seta de expansão à direita e **borda azul claro** para facilitar a separação visual — transformando-se automaticamente em **borda vermelha de alerta** quando o total fica abaixo do estoque mínimo.
* **Ordenação Sequencial (`1º`, `2º`, `3º`...):** Reordene os estágios dentro do grupo arrastando e soltando (*drag-and-drop* no Windows, Web e Android) ou pelos botões `↑` / `↓`.
* **Estoque Mínimo, Sugestão de Compra e Filtros:** Defina estoque mínimo e quantidade sugerida de compra para cada grupo, filtre rapidamente os itens/grupos com **estoque baixo** fora do relatório e emita **Relatórios Detalhados de Grupos (PDF/CSV)** com filtro exclusivo para itens abaixo do mínimo.
* **Exclusão Seletiva no Relatório de Necessidade:** Dentro de cada grupo, marque ou desmarque em 1 clique os itens que não devem entrar no cálculo automático do Relatório de Necessidade.

### 2. Divisão de Estoque por Categorias (Globais e Particulares) e Transferência Interna
* **Saldo Fracionado no Mesmo Item:** Divida a quantidade total de um produto entre várias categorias (ex: `500 un` em *Revisar* + `500 un` em *Componente PTH* = `1000 un` no total).
* **Categorias Globais e Particulares do Item:** Crie categorias particulares diretamente dentro do produto quando não quiser exibi-las na barra global de categorias — uma categoria só passa a aparecer na barra geral quando utilizada em mais de um item.
* **Movimentação Guiada e Transferência entre Categorias:** Ao dar `+`, `-` ou `Pegar...` em um item com estoque dividido, o sistema pergunta em qual categoria movimentar. Também permite **transferir unidades entre categorias do mesmo item** (ajustes unitários rápidos sem PIN; grandes quantidades protegidas por PIN).

### 3. Insumos (BOM) e Relatório de Necessidade Inteligente com Substitutos
* **Cadastro Opcional de Insumos por Item:** Associe os componentes/insumos necessários para montar cada placa ou produto (quantidade por unidade fabricada).
* **Relatório de Necessidade Personalizável (PDF e CSV):** Selecione os produtos e quantidades a fabricar e escolha exatamente quais campos/colunas exibir ou ocultar na prévia, PDF e CSV (`Cód. Int.`, `Obs. / Posição`, `Onde é usado`, `Substitutos`, `Localização`, `Estoque` e `Falta / Status`) — ideal tanto para compras quanto para folhas enxutas de montagem na bancada.
* **Fluxo Linear Cumulativo nos Grupos:** Ao abrir o Relatório de Necessidade na aba **Grupos**, os estágios seguintes em sequência herdam e acumulam automaticamente o fluxo linear de produção (ex.: se a Posição `1º` fora do relatório tem `100`, e a Posição `2º` tem `50`, o relatório pré-seleciona **`100`** para a `2º` e **`150`** para a `3º`; se a `2º` tiver `0`, pré-seleciona **`100`** em cada), mantendo edição manual livre.
* **Insumos Substitutos em Dois Níveis (Gerais no Componente + Específicos por Produto) em Campo Separado:**
  * **Substitutos Gerais (no próprio componente):** Pelo menu `⋮ -> Substitutos Gerais` no card do componente (ou dentro de *Editar item*), cadastre componentes substitutos globais que passam a valer **automaticamente em todos os produtos** que utilizem aquele componente como insumo.
  * **Substitutos Específicos (por produto):** Dentro da lista de insumos de cada produto (`Insumos / Lista de Materiais`), cadastre substitutos válidos **apenas para aquele produto** (nunca vazam para outras placas) e visualize também os substitutos gerais herdados.
  * No Relatório de Necessidade, as colunas **`Estoque`** e **`Falta / Status`** mostram **somente o insumo principal** (para saber exatamente o que comprar se quiser usar apenas o principal), enquanto as quantidades somadas com substitutos (marcados como `[Geral]` ou `[p/ Produto]`) aparecem em uma coluna/campo separado **`Com Substituto`** — reservando primeiro a demanda principal do substituto e emprestando apenas a sobra real, sem dupla contagem.

### 4. Relatórios Avançados em PDF e CSV (Setor com Filtro por Categorias e Saldo, Grupos, Necessidade e Histórico)
* **Filtros no Relatório de Setor:** Escolha uma ou múltiplas categorias específicas e ative **`Somente com estoque (> 0)`** para ocultar itens zerados ao gerar o relatório do setor.
* **Histórico Pré-Filtrado pelo Setor Ativo:** Ao abrir o histórico estando em um setor específico, as movimentações daquele setor já abrem filtradas automaticamente (com chips rápidos para alternar de setor ou ver *Todos*).
* **Exportação Direta em PDF (`Exportar PDF`), `Imprimir` e `Salvar / Copiar CSV`** em todos os módulos (Setores, Arquivados, Grupos, Necessidade de Insumos e Histórico).

### 5. Compatibilidade Total: Windows 10/11, Windows 7 (Web Local) e Android
* **Pacote Windows 7 (`LuxprymeStock-Win7.zip`):** Execução local via navegador moderno (Chrome/Edge) com launcher 1-clique e **setas laterais `<` / `>`** nas barras horizontais de setores e categorias para máquinas sem rolagem horizontal.
* **Rolagem Horizontal com Rodinha do Mouse** no Windows Desktop e **layout responsivo revisado para Android** em todos os diálogos e painéis.

### 6. Arquitetura Local-First Zero-Latency (0ms), Cliques Rápidos Seguros e Notificações Inteligentes
* **Resposta em 0ms & Fila Offline:** Todas as mutações gravam imediatamente em memória/disco e sincronizam em segundo plano com o Supabase (`syncAllWithSupabase` multi-tabela cobrindo produtos, categorias, setores, PINs, grupos, BOM e substitutos).
* **Cliques Rápidos (`+` / `-`) Sem Perda de Unidades:** Sequências rápidas de cliques acumulam com exatidão no saldo e no histórico.
* **Avisos Flutuantes (Toasts) com `×` e Controle de Cadência:** Botão `×` para fechar a qualquer momento, saída automática e substituição imediata durante cliques consecutivos para não enfileirar avisos antigos.
* **Unidades de Medida Flexíveis (`un`, `kg`, `g`, `m`, `cm`, `L`, `mL`), Produtos Arquivados por Setor, Lixeira e Busca Inteligente `O(N)` com Debounce.**

---

## 💻 Stack Tecnológica

| Camada | Tecnologia | Detalhes |
| :--- | :--- | :--- |
| **Frontend** | Flutter 3.47+ / Dart 3 | Suporte nativo multiplataforma (Windows 10/11 Desktop, Windows 7 Web Local e Android) |
| **Arquitetura** | Local-First Zero-Latency | Operações em 0ms na memória/disco + background workers + fila offline resiliente |
| **Banco de Dados Cloud** | Supabase (PostgreSQL 15) | Tabelas de produtos, categorias, setores, PINs, grupos N:N, BOM, substitutos e histórico |
| **Relatórios & Exportação** | PDF (A4 Direto) & CSV (UTF-8 BOM) | Relatórios de Setor (por categorias), Arquivados, Grupos, Necessidade (BOM) e Histórico |
| **Cache Local** | LocalCacheService (Disco / Web Storage) | Persistência local para operação 100% offline-first |
| **Tipografia** | Google Fonts (Inter / Montserrat) | Ergonomia visual de alta densidade de dados |
| **Testes Automatizados** | Flutter Test (73 testes) | Validação de busca `O(N)` por código, grupos N:N, fluxo linear cumulativo, divisão de categorias, BOM, substitutos gerais e por produto, campos personalizáveis, histórico por setor e RBAC |

---

## 📚 Documentação e Recursos

* 📘 **[Manual de Uso Completo (Markdown)](./MANUAL_DE_USO.md):** Guia passo a passo completo de todas as telas e recursos da versão 2.0.0.
* 📄 **[Manual de Uso Oficial em PDF (.pdf)](./Manual_de_Uso_Estoque_Luxpryme.pdf):** Versão diagramada em A4 pronta para leitura digital e impressão (Versão 2.0.0).
* 📑 **[Manual de Uso Oficial em Word (.docx)](./Manual_de_Uso_Estoque_Luxpryme.docx):** Versão editável em Word pronta para distribuição interna (Versão 2.0.0).
* 🚀 **[Estudo de Caso Técnico / LinkedIn](./CASE_STUDY_LINKEDIN.md):** Case study de engenharia de software com desafios, decisões arquiteturais e métricas de impacto.

---

## 📦 Como Compilar e Exportar

### 🤖 Gerar APK para Android
```bash
flutter build apk --release --no-tree-shake-icons
```
* O arquivo final gerado estará em:
  `build/app/outputs/flutter-apk/app-release.apk`

### 💻 Gerar Executável para Windows 10 / 11
```bash
flutter build windows --release --no-tree-shake-icons
```
* O executável nativo e as DLLs estarão em:
  `build/windows/x64/runner/Release/luxpryme_stock.exe`

### 🌐 Gerar Versão Web Local (Windows 7 / 10 / 11)
```bash
flutter build web --release --no-tree-shake-icons
```
* Os arquivos gerados estarão em `build/web/` (empacotados com `Iniciar_Estoque_Luxpryme_Win7.bat` e `servidor_win7.ps1` em `LuxprymeStock-Win7.zip`).

---

## 👥 Autoria e Administração

* **Desenvolvedor e Administrador Geral:** Tomas Pereyra (`tomibr20@gmail.com`)
* **Empresa:** Luxpryme Indústria Eletrônica

---

## 📄 Licença

Este software é distribuído sob licença **Proprietária e Confidencial**. Todos os direitos reservados à **Tomas Pereyra** e **Luxpryme Indústria Eletrônica**. Consulte o arquivo [LICENSE](./LICENSE) para obter detalhes completos sobre os termos de uso.
