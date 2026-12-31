# Esquema de Fechamento — schema `fechamento_folha` (Supabase)

> **Documento vivo.** Atualizado a cada etapa. **Nada é criado/alterado no banco sem "cria"/"ok" explícito do usuário.**
> Projeto longo, tocado **parte por parte**, no ritmo do usuário. Ele entrega cada pedaço; a gente estrutura junto.

Projeto Supabase: **TATÁ SUSHI | TATÁ POKE** — ref `aoqsbusfrffapjglpqjk`.
Branch de trabalho: `claude/sopa-esquema-fechamento-cmpqj1`.

---

## 0. Objetivo

Criar um schema **`fechamento_folha`** que consolide o que já existe no banco (RH: cargos, pontos, colaboradores)
**+** o financeiro, para montar o **fechamento mensal** de cada colaborador:

```
salário fixo + gorjeta + prêmio + extras − descontos − adiantamentos = líquido a pagar
```

---

## 1. Regras de trabalho (fixas)

1. **Ritmo do usuário.** Vamos parte por parte. O usuário passa o que criar primeiro; nada é adiantado por conta própria.
2. **Só mexe no banco com "cria" explícito.** Levantar/planejar/desenhar pode; `CREATE/ALTER/INSERT` só com o "ok".
3. **Erro = devolver, não insistir.** Se algo falhar, parar, mostrar o erro e corrigir junto.
4. **Documento vivo.** Toda decisão e toda tabela criada é registrada aqui, com data.

## 2. Padrão de arquitetura (herdado do projeto — ver `migracao.md`)

- **Tabela** de dados fica em **schema privado** (`fechamento_folha`) — o front **não** acessa direto.
- **Leitura/escrita do front** passa por **RPC `SECURITY DEFINER` em `tata_plus`** (`grant execute` só a `authenticated`, `revoke` de `public`/`anon`). **Nada de tabela em `tata_plus`.** RPC anônima (form público) vai no `public`.
- **Dashboard agrega no servidor** (a RPC devolve o resumo/net, poucas linhas). Nunca baixa a tabela inteira pra somar no front (teto de linhas do PostgREST).
- **Auditoria:** RPC de escrita carimba `criado_por` via `tata_plus.minha_matricula()` (não confia no front). `created_at timestamptz default now()`.

---

## 3. Decisões travadas ✅

| # | Decisão | Detalhe |
|---|---------|---------|
| 1 | **Schema novo: `fechamento_folha`** | schema dedicado (privado), no padrão de `operacao`/`manutencao` |
| 2 | **Gorjeta lançada dia a dia por loja** | usuário digita o valor por dia/loja; o sistema soma no mês e calcula o valor do ponto |
| 3 | **Folha com catálogo de tipos flexível** | `folha_tipos` (várias categorias, o usuário cria as que quiser) + `folha_lancamentos`. Categorias iniciais: Adiantamento/Vale, Descontos, Hora extra/Extra, Prêmio/Bonificação — e outras a criar |
| 4 | **Faturamento entra, mas é coadjuvante** | base secundária no mesmo schema; não é o foco |

---

## 4. O que já existe no banco (reaproveitar)

Modelo de **pontos** de gorjeta/prêmio já montado no schema `dp_rh`:

| Objeto | Campos-chave |
|--------|--------------|
| `dp_rh.cargos` | `cargo_id`, `cargo`, `departamento`, `unidade`, `salario_fixo`, `periculosidade`, `insalubridade`, **`ponto_gorjeta`**, **`ponto_premio`**, `pct_fixo`, `pct_bruto` |
| `dp_rh.cargos_loja_pontos` | `loja_nome`, `salario_min`, `piso_cct`, `piso_tata`, **`valor_pt_gorjeta`**, **`valor_pt_premio`**, `vigente_desde` |
| `dp_rh.cargos_salarios` (view) | já calcula `gorjeta_total`, `premio_total`, `bruto`, `abaixo_piso` |
| `tata_plus.profiles` | `matricula`, `nome`, `cargo`, `cargo_id`, `status`, `unidade`, `departamento`, `data_admissao`, `data_demissao` |
| `tata_plus.colaborador_lotacao` | `matricula`, `unidade`, `departamento`, `desde` (lotação ao longo do tempo) |

**Lojas cadastradas:** Itaim · Pinheiros · Poke - Pinheiros · Tatá House Itaim · Tatá House Pinheiros · Administrativo.
**Gorjeta hoje** só distribui em **Itaim** e **Pinheiros** (`valor_pt_gorjeta = 230`). Poke e Tatá House estão com gorjeta = 0 (só prêmio). *(a confirmar no fechamento)*

**Fonte dos números hoje:** a página `compliance/kpis/rh/gorjeta.html` está com os valores **chumbados no HTML** (valor do ponto mês a mês, gorjeta arrecadada, pedidos iFood). O schema novo vira a fonte real desses números.

---

## 5. Estrutura proposta (RASCUNHO — vai ser lapidada na conversa)

> Ainda **não criado**. Só o desenho inicial pra guiar a conversa.

- **`fechamento_folha.gorjeta_diaria`** — `data` · `loja` · `valor` · `pedidos_ifood` → alimenta o cálculo mensal do valor do ponto.
- **`fechamento_folha.folha_tipos`** — catálogo: `nome`, `sentido` (entrada/saída), ativo.
- **`fechamento_folha.folha_lancamentos`** — `matricula` · `competencia` · `tipo_id` · `valor` · obs.
- **`fechamento_folha.faturamento_diario`** — `data` · `loja` · `valor` (base secundária).
- **`fechamento_folha.fechamento_mensal`** — consolidado por colaborador/competência (fixo + gorjeta + prêmio + extras − descontos − vales = líquido).

---

## 6. Perguntas em aberto (a conversar, sem pressa)

- [ ] **Processo atual de fechamento**, passo a passo: onde estão os números, o que soma, o que desconta, o que sai no final (por pessoa ou resumo por loja?).
- [ ] **Gorjeta diária:** de onde vem o valor (digitado? % do faturamento / taxa de serviço?). Rateio só por **pontos do cargo** ou considera **presença** (dias trabalhados no mês)?
- [ ] **Ciclo/competência:** mês cheio (1–30) ou corte (ex.: 21–20)? Quando roda o fechamento?
- [ ] **Poke / Tatá House:** entram só com **prêmio**, ou ficam fora do fechamento?
- [ ] **Faturamento:** grão (dia/loja) e se separa por canal/forma de pagamento (salão, iFood, etc.).
- [ ] **Entrada do dado:** página manual no portal, importação de planilha, ou n8n?

---

## 7. Log de progresso

- [x] **20/08** — Levantamento do banco: schemas, referências de RH (cargos/pontos/colaboradores), lojas. Nenhuma tabela de gorjeta/folha/fechamento existe ainda.
- [x] **20/08** — Decisões 1–4 travadas com o usuário. Documento vivo criado.
- [x] **22/12** — Nome do schema definido pelo usuário: **`fechamento_folha`** (antes, `fechamento`). Roteiro das tabelas: `folha-base-de-dados.md`.
- [x] **22/12** — A tabela dos pedidos (Etapa 4) passa a se chamar **`meta_pedidos`** (antes, `orcamento_pedidos`), a pedido do usuário.
- [x] **22/12** — **Etapa 1 criada no banco** com o "cria" do usuário (`20270119_folha_competencias.sql`): `competencias`, `etapas` e a trava de mês fechado no `fechamento_folha`; histórico de quem fez em `registro.movimentacoes`. Novembro/2026, dezembro/2026 e janeiro/2027 abertos. Testada em transação desfeita (41 de 41).
- [x] **22/12** — Respostas do usuário para a Etapa 2: a troca de unidade vem do **RHID** (`profiles`), sem "de → para", e é identificada comparando o histórico; os pontos vêm de **Cargos e Salários**, pelo cargo da pessoa no cadastro; os pontos **não mudam no meio do mês**.
- [x] **22/12** — Ordem das tabelas definida pelo usuário: **por aba, começando pelo Faturamento**.
- [x] **22/12** — **Tabelas da aba Faturamento criadas no banco** com o "cria" do usuário (`20270120_folha_faturamento.sql`): `faturamento_mes` e `gorjeta_dia`, com trava por dia. Na trava de mês fechado, esvaziar uma tabela agora espera quem estiver fechando um mês. Testada em transação desfeita (41 de 41).
- [ ] Tabelas, uma a uma, conforme definido.
- [x] **22/12** — O Prêmio 2027 entra no mesmo processo do fechamento. Ordem definida pelo usuário: **front → back-end → base de dados**.
- [x] **22/12** — Protótipo do front: `compliance/kpis/rh/fechamento.html` (`GOV_PAGE_ID = governanca-kpis-rh-fechamento`), duplicado de `bancodehoras.html`.
  Abas: Sobre · Gorjeta · Premiação · Lançamentos · Fechamento · KPIs. Dados **fictícios**, só na memória; o bloco "DADOS DE EXEMPLO" sai na ligação com o banco.

- [x] **22/12** — **Unificado na Folha de Pagamento:** tudo passou para `compliance/kpis/rh/folha.html` (`governanca-kpis-rh-folha`), que mantém o Sobre e o Enviar Holerites.
  A `fechamento.html`, o card e a página no catálogo foram excluídos (`20270115_fechamento_na_folha.sql`).
- [x] **22/12** — **Premiação: regra separada da apuração** (pedido do usuário, modelo do Controle de Escala). Em cima, "Regra do prêmio" num quadro recolhível com seções
  (quem participa, valor do ponto, critérios e pesos, o que zera); embaixo, a tabela de apuração com uma coluna por critério. **Cada mês guarda a sua regra**: salvar vale para o mês e os próximos em aberto.
  Botões separados: `editar-regra-premio` (regra) e `editar-premio` (apurar) — `20270116_regra_premio_botao.sql`.
- [x] **22/12** — O usuário enviou a planilha real (21/10 a 15/11/2026). **Nenhum dado dela entra no repositório (público).** Todas as regras, inclusive a do prêmio, serão **reescritas**: as do protótipo são só exemplo.
- [x] **22/12** — **Estrutura geral no front**, espelhando as abas da planilha: Faturamento → Gorjeta → Premiação → Prêmio + Gorjeta → Lançamentos → Fechamento.
  - **Faturamento** (estrutura **aprovada** pelo usuário em 22/12): em cima, painel por unidade em carrossel, mês atual × anterior, com os indicadores do Excel; embaixo, unidades nas linhas e competências nas colunas (12 meses), com os indicadores em sublinhas (sem seleção) e a variação de cada mês. O serviço vem da soma dos dias da Gorjeta.
  - **Gorjeta** (Itaim e Pinheiros), página única, sem sub-abas: painel por unidade em carrossel (mês × anterior); dia a dia (unidades em blocos, dias nas colunas); por colaborador (pessoas nas linhas, dias nas colunas, valor do dia ou F de falta). Cada dia é dividido entre quem estava presente. Corrigir ou excluir um dia é pelo Lançar: escolher a data já lançada traz o valor.
  - **Prêmio + Gorjeta:** gorjeta + prêmio + banco de horas por pessoa, por unidade e mês a mês.
  - **Período:** do dia 16 ao dia 15 (novembro/2026 foi a transição, de 21/10 a 15/11).
  - Catálogo: `20270117_folha_faturamento_premio_gorjeta.sql`.
- [x] **22/12** — Ajustes do Faturamento: **três unidades** (Itaim, Pinheiros e Poke - Pinheiros; a Poke não reparte gorjeta, então serviço, repique, retenção e gorjeta ficam com traço); sem cartões de KPI; só o filtro de competência; sem título no painel e sem o botão Lançar no painel (passou para o drawer, com campo de unidade no formulário); "Pedidos Delivery"; tabela por competência sem negrito, sem Total e com linhas mais baixas. Última coluna: percentual acumulado em 12 meses (mês escolhido ÷ mesmo mês do ano anterior).
- [x] **22/12** — Gorjeta com o mesmo estilo do Faturamento (em validação pelo usuário): sem cartões de KPI, sem título e sem Lançar no painel (fica no drawer), diferenças em preto, tabelas sem negrito e mais baixas, dia a dia sem o bloco Total. Mantidos os filtros de unidade, departamento e busca.
- [x] **22/12** — Gorjeta: saiu o painel por unidade (mês × anterior). Ficam o dia a dia e o por colaborador. Mostra só a unidade do filtro, que nesta aba não tem "Todas".
- [x] **22/12** — Gorjeta em duas seções, como na planilha: **Apuração** (pontos por dia, base de pontos do mês, faltas, atestados, admissão e demissão, com formulário por pessoa) e **Valores distribuídos** (o rateio). Pessoas em blocos por departamento. Falta e atestado tiram a pessoa da divisão do dia. O botão usa o cadastro `editar-presenca`. No back-end, admissão, demissão e atestado podem vir dos cadastros do DP.
- [x] **22/12** — Apuração: cargo em coluna; linhas mais baixas; dentro do departamento, da maior pontuação para a menor e depois alfabética; vermelho = falta, suspensão e demissão, verde = admissão, azul = atestado, licença e afastamento; datas de admissão e demissão em dica sobre o nome.
- [x] **22/12** — **Premiação: base com a lógica da planilha.** A regra é por unidade e departamento. Prêmio = pontos × valor do ponto − metas não cumpridas (% do prêmio, somam 100% no departamento) + bônus (R$ por ponto). Cada meta é tudo ou nada.
  - Metas individuais são marcadas na célula da pessoa; as de departamento, em qualquer pessoa dele, e valem para todas (o quadro separado de metas coletivas foi retirado a pedido). Faltas, suspensões e atestados vêm da Apuração da Gorjeta; pedidos vêm do Faturamento.
  - Na página, a regra é só leitura. A edição abre pelo drawer (**Editar Regra do Prêmio**, `editar-regra-premio`), com todas as unidades.
  - **Pedidos:** janela **Orçamento de Pedidos** no drawer (`orcamento-pedidos`, `20270118_orcamento_pedidos_botao.sql`): delivery, por unidade e competência (16 a 15), ano inteiro, com colagem do Excel. Mínimo e máximo = % do orçamento, por unidade, na regra; um mês pode ter a faixa fixada à mão. Até o mínimo perde as duas metas; entre as faixas, a segunda; do máximo em diante, ganha o bônus. Mês sem orçamento = falta apurar. Mês fechado não muda. No banco: tabela própria, separada da regra.
  - Limites editáveis na regra: percentuais de pedidos (por unidade), faltas que zeram, atestados que descontam e que zeram.
  - Saíram o mínimo de dias e o proporcional aos dias (eram exemplo e não existem na planilha). Números do código são exemplo; os reais entram pela tela ou pelo banco.
  - **Back-end (pedido do usuário, a fazer):** a regra inteira fica no banco, por mês e unidade (valor do ponto, limites, metas, percentuais e bônus), e é alterada pela tela; nada de regra fixa no HTML. `regraExemplo()` sai junto com os dados fictícios.
  - A definir com o usuário: departamentos sem tabela própria (hoje pagam o prêmio cheio) e os pontos em que a planilha e o texto da regra divergem.
- [x] **22/12** — Apuração do prêmio: sem blocos de departamento, lista única (maior pontuação primeiro, depois alfabética). Uma coluna por meta, juntando as de mesmo nome; célula cinza = a meta não é do departamento da pessoa; peso por departamento na dica do cabeçalho. Cargo e pontos mais próximos.
- [x] **22/12** — **Orçamento de pedidos** passou para dentro de **Editar Regra do Prêmio**, como seção da unidade escolhida (percentuais, ano e grade mensal), com um só Salvar. Saiu o botão próprio do drawer. A permissão `orcamento-pedidos` ficou no banco sem uso (apagada em 29/12).
- [x] **22/12** — **Prêmio + Gorjeta** refeita como na planilha: um bloco por unidade, nomes em ordem alfabética, e por competência Gorjeta, Prêmio, BCH (banco de horas e bonificação) e Total recebido; no fim, a comparação dos dois últimos meses. Cada bloco fecha com Total, Média por ponto (total ÷ soma dos pontos do prêmio), FGTS, INSS e Total com encargos. Saíram os cartões e as três tabelas antigas.
  - O prêmio passou a ser proporcional aos dias na empresa no período (conferido na planilha), com a coluna % dias na Apuração do prêmio.
  - Cada unidade tem dois quadros: pessoas (com Total em carbon e Média por ponto) e encargos. As colunas têm a mesma largura e os quadros rolam juntos.
  - **Histórico:** mostra as 3 últimas competências; "Ver mais", no cabeçalho do primeiro mês à esquerda, abre mais 12 a cada toque ("Esconder" volta às 3). Cada mês fica na unidade em que a pessoa estava (lista `TROCAS`; quem trocou no meio do período tem o valor dividido pelos dias). Quem saiu em meses anteriores fica somado em "Desligados" ou "Transferidos", acima do Total, com botão para abrir os nomes. Fechamento e KPIs seguem com uma linha por pessoa, na unidade em que terminou o mês.
  - Para o back-end: gravar por competência a unidade, o cargo, os pontos e os valores de cada pessoa; a transferência precisa de data. Falta definir de onde ela vem (cadastro de movimentações?).
  - No fim, quadro "Geral das unidades": total e total com encargos de todas as unidades do filtro (some quando só há uma).
  - Última coluna: total do mês × média mensal dos 12 meses anteriores (ou dos que existirem; meses em que a pessoa não estava ficam fora).
  - Sem matrícula. Linha vertical escura separa as seções (nome, pontos, competências, comparação); clara, as colunas de dentro.
  - Definido: FGTS 8% e INSS 26,8% só sobre gorjeta e banco de horas (prêmio e bonificação não têm); demissão no período zera o prêmio; quadro de faturamento do delivery × bônus não entra.
- [x] **22/12** — **Lançamentos** refeita: é a lista de recados que o RH envia à contabilidade, em uma lista única, com os itens a enviar primeiro. Assuntos: Admissões (automática, com contribuição assistencial, vale-refeição 1% e vale-transporte 6% já marcados), Correções de cadastro (só recado, não altera o cadastro), Banco de horas (saldo, valor da hora = salário ÷ 220 × 1,5 e horas a pagar), Valores do mês e Premiação alterada (automática, quando o prêmio muda depois do primeiro envio).
  - **Arquivo da Contabilidade**, no menu: Excel com matrícula, colaborador e recado. Gerar numera o envio e trava os itens; o seguinte leva só o que é novo. No banco de horas vão só as horas. Envios anteriores podem ser baixados de novo.
  - Usa a permissão `exportar-csv`; avaliar permissão própria no back-end.
- [x] **22/12** — **Faturamento ligado ao banco** (só leitura): `tata_plus.folha_faturamento()`, migration `20270121_folha_faturamento_leitura.sql`. Confere a página e só devolve R$ com o Valor `folha` (cadastrado no catálogo, sem ninguém liberado; admin vê). O serviço é o do mês ou, sem ele, a soma de `gorjeta_dia`. Os meses do filtro dessa aba vêm de `competencias`; as outras abas seguem com exemplo.
- [x] **22/12** — **Lançar Faturamento grava no banco**: `tata_plus.folha_faturamento_salvar(competencia, unidade, dados)`, migration `20270122_folha_faturamento_salvar.sql`. Confere o botão `lancar-faturamento` e o Valor `folha`; grava só os campos alterados (vazio = não informado); recusa mês fechado e, com a etapa Gorjeta concluída, serviço/repique/retenção. O Poke só tem bruto, líquido e pedidos.
- [x] **22/12** — **Histórico da gorjeta no banco**, de janeiro/2024 a novembro/2026: o serviço de cada dia em `gorjeta_dia` e o resultado de cada pessoa, por mês e unidade, em `resultado_mes` (migration `20270123_folha_resultado_mes.sql`). Conferido linha por linha com a planilha. Os meses seguem abertos até o prêmio entrar e tudo ser conferido. A página ainda não lê esse histórico.
- [x] **22/12** — **Apuração do dia no banco**, dos mesmos meses: quem ficou fora da divisão da gorjeta em cada dia, com o motivo, em `presenca_dia` (migration `20270124_folha_presenca_dia.sql`). Só as exceções: sem linha = presente. Refeita no banco, a conta dia a dia bate com o que cada pessoa recebeu em 46 dos 57 fechamentos (mês × unidade); os outros estão explicados no roteiro. Foi a última inserção feita por aqui: as próximas são de outro agente.
- [x] **22/12** — **Aba Gorjeta ligada ao banco:** leitura do mês (`tata_plus.folha_gorjeta`) e lançamento e exclusão do valor do dia (`folha_gorjeta_salvar` e `_excluir`). Mês importado já foi pago e não muda pela página. Aplicada direto no banco; o arquivo entrou depois, igual ao aplicado: `20270125_folha_gorjeta.sql`.
- [x] **23/12** — **Provisão de novembro/2026 explicada.** A coluna `faturamento_mes.provisao` é o adiantamento de parte do serviço de 16 a 20/11, por causa da mudança de período. Com ela e com a redistribuição das rescisões, novembro fecha ao centavo, pessoa por pessoa, nas duas unidades.
- [x] **23/12** — **Base do mês e gorjeta do mês aberto criadas no banco** com o "cria" do usuário (`20270126_folha_base_do_mes.sql`). Dezembro/2026 passa a ser calculado pelo cadastro (equipe, pontos, faltas, atestados, férias e folgas), com ajuste manual e rotina diária às 8h40. A provisão entra na leitura e aceita desconto (valor negativo): em dezembro, 2 das 4 parcelas no Itaim e nenhuma em Pinheiros. A página já soma a provisão ao total da pessoa.
- [x] **29/12** — **Desconto da provisão por dia** (`20270127_folha_desconto_por_dia.sql`): sai em partes iguais de cada dia contabilizado, como na planilha de dezembro, e não mais de uma vez no fim do mês. Os dias de dezembro foram lançados hoje.
- [x] **29/12** — **Banco da aba Premiação criado** com o "cria" do usuário (`20270128_folha_premiacao.sql`), de janeiro/2027 em diante: regra por mês e unidade, metas por departamento, marcações, orçamento de pedidos do ano inteiro e a conta do prêmio de todas as unidades. Dias de INSS e de licença-maternidade não contam. Janeiro começou sem metas: até a regra ser preenchida na página, o prêmio é o cheio. A aba já pode ser ligada.
- [x] **30/12** — **Banco da aba Prêmio + Gorjeta criado** com o "cria" do usuário (`20270129_folha_premio_gorjeta.sql`): gorjeta, prêmio, banco de horas e bonificação de cada pessoa, mês a mês, com o mesmo valor em todas as abas; FGTS e INSS com vigência; total da gorjeta por pessoa também no mês aberto; e a retenção do mês anterior copiada quando o mês abre. Os meses até dezembro/2026 ainda só têm a gorjeta. A aba já pode ser ligada.
- [x] **30/12** — **Banco da aba Lançamentos criado** com o "cria" do usuário (`20270130_folha_lancamentos.sql`), de janeiro/2027 em diante: seis tabelas, a leitura `folha_fechamento` (Lançamentos, Fechamento e KPIs) e sete gravações. A aba já pode ser ligada.
  - **Banco de horas:** não entra sozinho. As horas a pagar são digitadas na coluna BCH de Prêmio + Gorjeta, até o saldo do RHID. O valor da hora passa a ser dividido pelas horas mensais do contrato (210 ou 150, pela aba Direitos), e não por 220.
  - Banco de horas e bonificação aparecem em Prêmio + Gorjeta assim que são lançados.
- [x] **30/12** — **Contrato e salário de cada pessoa** (`20270131_folha_contrato_e_banco_de_horas.sql`): as horas do contrato vêm da aba Direitos do Headcount, e não mais da jornada no RHID. Quem tem contrato de 150 horas recebe salário do cargo × 150 ÷ 210, no fixo e no valor da hora do banco de horas. Estagiário e aprendiz não mudam: o salário do cargo já é o deles.
  - **Janela do banco de horas:** a leitura traz todos do mês, com o saldo negativo (`saldo_real`), para a célula BCH abrir sempre a mesma janela, com as horas negativas à mostra.
- [x] **30/12** — **Histórico da Premiação no banco** com o "cria" do usuário (`20270201_folha_premiacao_historico.sql`): cada mês anterior a janeiro/2027 aparece na aba assim que o prêmio dele é gravado, sem nova mudança. Só leitura e só com o valor pago: sem regra, metas, descontos nem bônus. Começa por dezembro/2026. Para a tela: `calculado` falso.
- [x] **30/12** — **Indicadores da Premiação nos meses importados** (`20270202_folha_premiacao_indicadores.sql`), com o ok do usuário: cada pessoa passa a ter o resultado e o desconto de cada indicador, o prêmio cheio e o motivo de quem perdeu tudo. O banco só aceita o detalhe que fecha ao centavo com o valor pago. Começa por dezembro/2026, com a planilha importada pelo outro agente. Para a tela: `detalhado`.
- [x] **30/12** — **Fechamento e KPIs criados no banco** com o "cria" do usuário (`20270203_folha_fechar_mes.sql`): conferir (uma ou várias pessoas), concluir ou reabrir etapa e fechar o mês. Ao fechar, o banco guarda a foto do mês, que passa a ser lida em todas as abas e não muda mais, mesmo que o cadastro mude. Um mês fecha depois do outro e não reabre.
  - **PJ fora do Fechamento** (decisão do usuário): quem é PJ na aba Direitos não aparece no Fechamento, nos KPIs nem nos Lançamentos. Nas outras abas nada muda.
  - Na aba Gorjeta, os departamentos vêm sempre em ordem alfabética.
- [x] **30/12** — **Acréscimo no prêmio** com o "cria" do usuário (`20270204_folha_premio_acrescimo.sql`): valor e motivo lançados à mão, por pessoa, unidade e mês. Entra inteiro no total, mesmo para quem perdeu o prêmio, e vale igual em todas as abas e no arquivo da contabilidade.
- [x] **31/12** — **Quem recebe prêmio vem da aba Direitos** (diretriz do usuário, `20270209_folha_premio_por_direitos.sql`): Direitos diz quem recebe, e o cargo, quantos pontos. De janeiro/2027 em diante. Quem entra em cargo com ponto é registrado sozinho. Falta a aba Direitos mostrar e mudar o prêmio na tela.
- [ ] A definir com o usuário: em que meses saem as parcelas que faltam da provisão (2 no Itaim e 4 em Pinheiros); onde lançar a gorjeta paga na rescisão; e se quem está no INSS ou em licença-maternidade fica com o fixo cheio, como hoje.
- [ ] A planilha também tem, para etapas futuras: 13º e 1/3 de férias sobre gorjeta, encargos, conferências de faltas, VT e plano de saúde, e a folha processada.

### Regras provisórias no protótipo (a confirmar)
- Gorjeta: serviço do dia menos a retenção, dividido pelos pontos de quem estava presente no dia; repique rateado pelos pontos do mês.
- Prêmio: já no banco. A conta está em `folha-base-de-dados.md`, seção 4.
- Total antes de INSS/IRRF. Total que muda depois de conferido volta para "Mudou, rever". Mês só fecha com as etapas concluídas e todos conferidos.

### Antes de publicar
- [x] Página, abas e botões cadastrados no catálogo de acessos, sem liberar ninguém (`20270114_fechamento_folha_pagina.sql`).
- [x] Card no menu do RH.
- [ ] Valores em R$ mascarados no servidor (nível Valor); cálculo no servidor, não na página.
