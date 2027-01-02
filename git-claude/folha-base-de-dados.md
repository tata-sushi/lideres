# Folha de Pagamento: instruções para criar a base de dados

> **Como usar:** cole o bloco "Comando" em uma sessão do Claude Code neste repositório.
> **Criadas em 22/12/2026:** a Etapa 1, a Etapa 3 (tabelas da aba Faturamento e da apuração da gorjeta), `resultado_mes`, só com a gorjeta (parte da Etapa 6), e as funções da aba Gorjeta.
> **Criada em 23/12/2026:** a Etapa 2 (`20270126_folha_base_do_mes.sql`).
> **Criada em 29/12/2026:** a Etapa 4, com as funções da aba Premiação (`20270128_folha_premiacao.sql`).
> **Criadas em 30/12/2026:** a aba Prêmio + Gorjeta e o total da gorjeta por pessoa (`20270129_folha_premio_gorjeta.sql`); a Etapa 5, com a leitura das abas Lançamentos, Fechamento e KPIs (`20270130_folha_lancamentos.sql`); as horas do contrato pela aba Direitos, com o salário proporcional e a janela do banco de horas para todos (`20270131_folha_contrato_e_banco_de_horas.sql`); o histórico da aba Premiação (`20270201_folha_premiacao_historico.sql`), com os indicadores de cada pessoa (`20270202_folha_premiacao_indicadores.sql`); e o fechamento do mês: conferir, concluir etapa e fechar, com a foto do mês e sem os PJ (`20270203_folha_fechar_mes.sql`); e o acréscimo no prêmio, lançado à mão (`20270204_folha_premio_acrescimo.sql`). Faltam a gorjeta paga na rescisão, as parcelas da provisão e o histórico do prêmio, do banco de horas e da bonificação até novembro/2026. Cada parte só roda depois do "cria" do usuário.
> **Criados em 31/12/2026:** o feriado pago na aba Prêmio + Gorjeta (`20270208_folha_feriado_pago.sql`), quem recebe prêmio pela aba Direitos (`20270209_folha_premio_por_direitos.sql`), as tabelas da aba Evolução (`20270211_folha_evolucao.sql`), o FGTS e o INSS na aba Gorjeta (`20270212_folha_gorjeta_encargos.sql`), o lugar do faturamento de 2018 a 2023 (`20270213_folha_faturamento_anterior.sql`) e o limite do prêmio por departamento, no histórico (`20270214_folha_limite_por_departamento.sql`).
> **Criados em 01/01/2027:** a diferença da gorjeta, com a justificativa (`20270215_folha_gorjeta_diferenca.sql`), a entrada da gorjeta de 2018 a 2023 (`20270216_folha_gorjeta_anterior.sql`), o lugar dos encargos da gorjeta de 2018 a 2023 (`20270217_folha_gorjeta_encargos_historico.sql`), os meses de 2018 a 2023 na aba Gorjeta (`20270219_folha_gorjeta_meses_anteriores.sql`), a trava do faturamento em mês já pago (`20270220_folha_faturamento_mes_pago.sql`), a filial 2 como Itaim na aba Evolução (`20270221_folha_evolucao_filial_2.sql`), a lista de desligados da aba Evolução (`20270222_folha_evolucao_desligados.sql`), a média mensal do líquido na aba Evolução (`20270223_folha_evolucao_media.sql`), a rescisão no líquido do mês da saída, na aba Evolução (`20270224_folha_evolucao_rescisao.sql`) e quem saiu e voltou na mesma linha do tempo, na aba Evolução (`20270225_folha_evolucao_recontratacoes.sql`), os meses de quem é PJ, na aba Evolução (`20270226_folha_evolucao_pj.sql`), os pedidos de antes de 2024 no Controle de vendas (`20270227_folha_vendas_anteriores.sql`), a entrada do prêmio de antes de 2024 (`20270228_folha_premio_anterior.sql`), o motivo de quem zerou o prêmio, para a aba Lançamentos (`20270301_folha_premio_zerado.sql`) e o lembrete ao lado do mês com prêmio sem tributação (`20270302_folha_lembrete_do_mes.sql`).
> **Criados em 02/01/2027:** o lugar do banco de horas, do feriado e do % do mês de antes de 2024 (`20270303_folha_resultado_anterior_completar.sql`), a gorjeta de antes de 2024 sem o ponto (`20270304_folha_gorjeta_anterior_sem_ponto.sql`), as duas gorjetas de abril/2018 (`20270305_folha_gorjeta_abril_2018.sql`), os meses de 2018 a 2023 na aba Prêmio + Gorjeta (`20270306_folha_premio_gorjeta_meses_anteriores.sql`), o fechamento dessas duas gorjetas, que ficaram sem uso (`20270307_folha_gorjeta_abril_2018_fechada.sql`), a data de saída da aba Prêmio + Gorjeta pela tabela de Demissões (`20270308_folha_premio_gorjeta_saida.sql`) e o feriado automático (`20270309_folha_feriado_automatico.sql`).
> O repositório é público: **nunca** escrever nomes, CPFs, matrículas, salários ou valores reais em arquivo, migration, teste, commit ou PR.

## Comando

```text
Crie a base de dados da página Folha de Pagamento (compliance/kpis/rh/folha.html) no Supabase
aoqsbusfrffapjglpqjk, seguindo git-claude/folha-base-de-dados.md.

Antes de começar, leia: git-claude/folha-base-de-dados.md, git-claude/fechamento.md, git-claude/migracao.md
e as skills controle-de-acessos-e-visibilidade e controle-de-login-e-logs.

Regras:
1. Uma etapa por vez, na ordem do documento. Em cada uma: mostre em palavras simples o que vai criar,
   espere eu dizer "cria", aplique, confira e me diga o resultado.
2. Se der erro, pare e me mostre. Não tente outro caminho sem falar comigo.
3. Confira o banco antes de criar: nomes e colunas podem ter mudado desde que o documento foi escrito.
4. Não altere nem apague tabela que já existe sem me perguntar. Reaproveite pessoas, cargos, ausências e
   sanções; não duplique cadastro.
5. Mês fechado não muda. Nenhuma função pode alterar uma competência fechada.
6. Todo cálculo é no servidor. A página só mostra o resultado.
7. Dados reais só no banco. Nada real em arquivo, migration, commit ou PR.
8. Cada etapa vira uma migration em supabase/migrations, com o próximo número livre.
9. Se faltar uma decisão da lista "Decisões pendentes", pergunte antes da etapa que depende dela.
```

## 1. O que já existe e será reaproveitado

| Dado | Onde está | Atenção |
|---|---|---|
| Pessoas, admissão, demissão | `tata_plus.profiles` | Guarda só a situação de hoje |
| Lotação | `tata_plus.colaborador_lotacao` | **Uma linha por pessoa**: a troca de unidade apaga a anterior. Não serve de histórico |
| Pontos e salário do cargo | `dp_rh.cargos` | Liga com a pessoa pelo código `cargo-departamento-unidade`, sem diferença de maiúscula, acento e espaço. Assim bate para quase todos (conferido em 22/12/2026) e dispensa tabela de ligação |
| Valor do ponto e piso | `dp_rh.cargos_loja_pontos` | Já tem vigência (`vigente_desde`) |
| Faltas, atestados, licenças | `dp_rh.ausencias` | Ignorar `excluido = true`. Se `devolutiva` diz que não foi falta (folga, atestado, banco de horas, trabalhou), vale a devolutiva: o RHID mantém `tipo = 'Falta'` |
| Suspensões e advertências | `dp_rh.sancoes` | Guarda o dia da **ocorrência**, não o dia cumprido: não entra na conta da presença. O dia cumprido é o de `ausencias` |
| Férias | `dp_rh.ferias` | Até três períodos por linha. Só vale `aprovado = 'Sim'` |
| Folgas | `dp_rh.escala_dias` | `folga = true`; `Curso` é trabalho |
| Banco de horas | `dp_rh.ponto_dia` | `bh_final_min` = saldo no fim do dia; `bh_ajustado_min` negativo = baixa. A carga é diária e só relê os últimos 7 dias |
| Horas do contrato | `dp_rh.colaborador_direitos` | É a aba Direitos do Headcount (`direito = 'contrato'`): 210 ou 150 horas por mês, com data de início e fim. PJ não tem horas |
| Quem recebe prêmio | `dp_rh.colaborador_direitos` | `direito = 'premio'`, com `detalhes.recebe` verdadeiro ou falso, data de início e fim. O cargo diz só quantos pontos |
| Feriado trabalhado e pago | `dp_rh.feriados_horas` | `decisao = 'Pagamento'`: de janeiro/2027 em diante, entra sozinho na folha (Etapa 5). Líder sem ponto é inserido à mão na página Feriados (`origem = 'manual'`). O RHID soma essas horas ao saldo do banco de horas e só tira depois, com uma baixa dos mesmos minutos |
| Acessos | `tata_plus.governanca_abas` | Abas e botões da página já cadastrados |

**Unidades:** a página usa Itaim, Pinheiros, Poke - Pinheiros, Tatá House Itaim e Administrativo. A única diferença no cadastro de pessoas é "Tatá House", que aqui é "Tatá House Itaim". Padronizar na leitura, sem alterar o cadastro.

## 2. Padrão obrigatório

- Schema privado `fechamento_folha`: `revoke all` de `public`, `anon` e `authenticated`; RLS ligado em todas as tabelas, sem policy.
- A página só acessa funções `security definer` em `tata_plus`, com `set search_path` fixo, `revoke` de `public` e `anon` e `grant execute` só a `authenticated`.
- Toda função confere a página (`gov_tenho_acesso('governanca-kpis-rh-folha')`). Toda ação confere também o botão (`pode_botao('governanca-kpis-rh-folha::<botão>')`).
- Valores em R$ só saem com `pode_ver_valores('folha')` (área já cadastrada). Sem permissão, a função devolve `null`.
- Quem fez vem do login, por gatilho (`atualizado_em`, `atualizado_por`), nunca da página. Molde em `controle-de-login-e-logs/references/registro.md`, §4: o schema `registro` e as funções dos gatilhos já existem (Etapa 1).
- Dinheiro em `numeric(14,2)`, percentual e pontos em `numeric`, data em `date`, competência em `text` no formato `AAAA-MM`.

## 3. Etapas

**Ordem (pedido do usuário, 22/12/2026):** as tabelas são criadas por aba da página, começando pelo **Faturamento** ✔.

### Etapa 1: competências ✔ criada (`20270119_folha_competencias.sql`)
- **`fechamento_folha.competencias`**: `competencia` (PK), `inicio`, `fim`, `fechada`, `fechada_em`, `fechada_por`.
  - Período do dia 16 ao dia 15. Até outubro/2026 era de 21 a 20; novembro/2026 foi a transição (21/10 a 15/11). Períodos não podem se sobrepor.
- **`fechamento_folha.etapas`**: `competencia`, `etapa` (gorjeta, premiacao, lancamentos), `concluida`. PK nas duas primeiras.
- Função interna `competencia_aberta(competencia)`, usada por toda gravação.
- **Trava pronta para as próximas etapas:** toda tabela com a coluna `competencia` recebe o gatilho `fechamento_folha.travar_mes_fechado()`, por linha e no `truncate`, como em `etapas`. Tabela com a coluna `data` usa `fechamento_folha.travar_dia_fechado()` por linha, que acha o mês com `mes_do_dia(data)`, e a mesma `travar_mes_fechado()` no `truncate`, como em `gorjeta_dia`.
- Meses cadastrados, todos abertos: de janeiro/2024 a janeiro/2027. Mês fechado não reabre nem aceita linha nova: só fechar os antigos depois de importar e conferir tudo (Etapa 6).
- **Meses antes de janeiro/2024 (`20270213`):** cabem na tabela, de abril/2018 em diante, mas **só para o faturamento, a gorjeta paga** (`resultado_mes`, `20270216`), **o prêmio pago** (`20270228`) **e o banco de horas, o feriado e o % do mês** (`20270303`). Não são mês da folha: `competencia_aberta()` e `gorjeta_lancavel()` respondem falso, as outras tabelas recusam, a rotina diária não mexe e só as abas Faturamento, Gorjeta, Prêmio + Gorjeta (`20270306`) e, quando há prêmio, Premiação mostram. Ficam sempre abertos: a tabela recusa `fechada`, porque fechar um deles travaria a unidade de quem já trabalhava aqui (`travar_lotacao_fechada`). Função nova que listar os meses precisa começar em `'2024-01'`.

### Etapa 2: histórico de unidade e base do mês (entra com a aba Gorjeta)
**Decisões do usuário (22/12/2026):** a troca de unidade vem do RHID (`profiles`), que mostra só a situação nova, sem "de → para": ela é identificada comparando o histórico. Os pontos vêm de Cargos e Salários, pelo cargo da pessoa no cadastro. Os pontos **não mudam no meio do mês**.

✔ **Criada em 23/12/2026** (`20270126_folha_base_do_mes.sql`). Começa em **dezembro/2026**; os meses anteriores vêm da planilha (`resultado_mes`).
- **`fechamento_folha.lotacoes`**: `matricula`, `desde`, `unidade`, `departamento`. PK em `matricula + desde`. A linha anterior fica guardada. A data é o dia em que a mudança chegou do RHID (`tata_plus.colaborador_lotacao.desde`).
  - Primeira carga: de onde veio quem trocou depois de 16/11/2026 sai da planilha de novembro ou, se a pessoa não estava nela, da última ausência antes da troca.
- **`fechamento_folha.pessoa_mes`** (base do mês): `competencia`, `matricula`, `inicio`, `fim`, `unidade`, `departamento`, `cargo`, `cargo_id`, `ponto_gorjeta`, `ponto_premio`, `salario_fixo`. PK em `competencia + matricula + inicio`. Quem troca de unidade no mês tem uma linha por unidade, com os pontos do cargo em cada uma.
  - Quem sai de uma unidade e volta para ela no mesmo mês fica com um só departamento, cargo e pontos nela: os que o mês já guardou ou, se ainda não guardou, os da volta (`20270203_folha_fechar_mes.sql`). A foto do mês tem uma linha por pessoa e unidade.
  - Cargo que não existe em Cargos e Salários: `cargo_id` e pontos nulos, e a pessoa fica fora da divisão até o cargo ser cadastrado. A página mostra como pendência.
- **`rotina_diaria()`**, às 8h40, depois do RHID (8h): abre o mês novo no dia 16, guarda as trocas e atualiza admissão, demissão e unidade dos meses abertos. Cargo, pontos e salário já gravados não mudam no meio do mês. Nunca em mês fechado.
  - De janeiro/2027 em diante, também cria a regra do prêmio (Etapa 4) e preenche a retenção vazia do Itaim e de Pinheiros com a do mês anterior (`copiar_retencao`): sem ela a gorjeta não calcula. O que for lançado na página vale mais.
- **`apuracao(competencia)`**: uma linha por pessoa, unidade e dia, com os pontos com que entrou na divisão e o motivo. É a única conta de presença: a página e, depois, o fechamento usam esta. Nos meses importados, devolve o que está gravado. No mês aberto, vale nesta ordem: fora da empresa ou em outra unidade, ajuste manual, absenteísmo (valendo a devolutiva), férias, escala, presente.
- **`fica_na_divisao(codigo, motivo)`**: o único lugar da regra de quem continua na divisão.
- **`pendencias_gorjeta(competencia)`**: só o que pode mudar o valor de alguém: cargo fora de Cargos e Salários, falta sem devolutiva, folga na escala e falta no absenteísmo, ausência sem regra e suspensão sem o dia cumprido.
- No fim, a própria migration confere que os meses importados continuam iguais. Qualquer diferença desfaz tudo.
- **Conferida com a planilha de dezembro/2026** (print de Pinheiros, 22 dias legíveis): explicadas as diferenças de cadastro (admissão, demissão, troca de unidade e pontos), os pontos do dia batem em 21; no outro, a diferença é de 1 ponto em 150.
- **Dia sem nenhum registro conta como presente**, mesmo no meio de faltas ou de um atestado. Aconteceu em dezembro/2026. Incluir essa pendência na próxima migration.

### Etapa 3: faturamento e gorjeta
- **`fechamento_folha.faturamento_mes`** ✔ criada (`20270120_folha_faturamento.sql`): `competencia`, `unidade` (Itaim, Pinheiros, Poke - Pinheiros ou, só nos meses antigos, Mooca), `bruto`, `liquido`, `salao`, `servico`, `repique`, `retencao_pct`, `pedidos`, `provisao`, `provisao_motivo`. PK nas duas primeiras.
  - `provisao` (criada direto no banco em 23/12/2026, registrada em `20270126`): adiantamento de gorjeta, antes da retenção. Em novembro/2026, parte do serviço de 16 a 20/11 foi adiantada por causa da mudança de período. Positiva no mês em que foi paga; **negativa nos meses em que é descontada**. O adiantamento não faz parte de nenhum dia: é dividido pelos pontos de quem estava na divisão no último dia do período. Isso vale só para novembro/2026.
  - **Diferença da gorjeta (regra do usuário, 01/01/2027; `20270215`):** a soma dos dias deve ser igual ao serviço do Faturamento. Quando há diferença a descontar ou a somar, ela é cadastrada em `provisao`, com a justificativa em `provisao_motivo`, obrigatória de janeiro/2027 em diante. É dividida **por igual entre os dias em que a loja funcionou**, antes da retenção: negativa desconta, positiva soma.
    - Mês aberto: conta os dias lançados e os que faltam até o fim do período (em Pinheiros, sem as segundas). Dia sem gorjeta lançada no meio do mês = loja fechada. No fim do mês, a soma das partes é o valor cadastrado.
    - Os dias são lançados com o valor cheio do sistema. Lançar o dia já reduzido e também cadastrar a diferença descontaria duas vezes.
    - Não serve para anotar diferença de mês antigo: mudaria os dias. Nas planilhas, até novembro/2026, a célula "Diferença" era só conferência.
  - **Desconto (regra do usuário, 29/12/2026):** sai em partes iguais de cada dia contabilizado, antes da retenção (`desconto_dia`, `20270127_folha_desconto_por_dia.sql`). É a conta da planilha de dezembro. O valor lançado em `gorjeta_dia` continua o original: o desconto entra só na leitura.
  - **Dezembro/2026 (decisão do usuário):** descontadas 2 das 4 parcelas no Itaim e nenhuma em Pinheiros. Já gravado.
  - **Meses antes de janeiro/2024:** gravados direto no banco. Pela página, `folha_faturamento_salvar` recusa esses meses e a Mooca.
  - **Mês já pago não muda pela página (pedido do usuário, 01/01/2027; `20270220`):** `faturamento_lancavel()` usa o mesmo critério da gorjeta: mês aberto e sem resultado importado. Com a etapa Gorjeta concluída, o mês continua lançável, menos serviço, repique e retenção.
  - `servico` foi importado em todos os meses. Sem ele, o valor do serviço é a soma de `gorjeta_dia`. Onde os dois diferem, é a soma dos dias que explica o que a equipe recebeu.
  - A Poke não reparte gorjeta: sem serviço, repique e retenção.
  - Serviço + repique, gorjeta dos colaboradores e percentuais não são guardados: saem da conta.
- **`fechamento_folha.gorjeta_dia`** ✔ criada (mesma migration): `data`, `unidade`, `valor` (serviço do dia, antes da retenção). PK nas duas primeiras. Só Itaim e Pinheiros. Importada de 21/12/2023 a 15/11/2026; até fevereiro/2025, o valor do dia inclui repique.
- **`fechamento_folha.presenca_dia`** ✔ criada (`20270124_folha_presenca_dia.sql`), só com as exceções; sem linha = presente, com os pontos do mês: `data`, `matricula`, `unidade`, `codigo`, `pontos`, `origem` (`ausencias`, `sancoes`, `manual` ou `importado`). PK nas três primeiras.
  - `pontos` é com quantos pontos a pessoa entrou na divisão do dia: 0 = ficou fora. Só o código `P` tem pontos.
  - Quem trocou de unidade tem linha nas duas: o dia em que não estava em uma é `TRO` nela.
  - Importada de 21/12/2023 a 15/11/2026. Nos meses atuais, a tabela só guarda o ajuste manual, que vale mais que o cadastro; o resto é lido na hora por `apuracao()`.
  - **Conta do dia:** valor do dia × (1 − retenção) × pontos da pessoa ÷ soma dos pontos de quem estava na divisão.

| Cadastro | Código na apuração |
|---|---|
| Falta | `F` |
| Suspensão | `S` |
| Atestado Médico | `A` |
| Licença (maternidade, paternidade, nojo) | `L` |
| Afastamento INSS, Suspensão de Contrato | `AF` |
| Folga, Folga Feriado, Folga Aniversário, Banco de Horas, Férias | `FO` |
| Antes da admissão | `ADM` |
| Depois da demissão | `DEM` |
| Em outra unidade, ou em cargo que não recebe gorjeta | `TRO` |
| Presente com outra pontuação naquele dia | `P` |
| Trabalhou, mas esqueceu de registrar o ponto | presente (sem linha) |

**Como o histórico foi pago** (base para as decisões pendentes; o cadastro de ausências só existe desde janeiro/2025):
- Férias, folgas, Banco de Horas, licença-paternidade e nojo: a pessoa continuou na divisão na grande maioria dos dias.
- Atestado: continuou de janeiro a maio/2025; desde junho/2025, sai.
- Falta, suspensão, Afastamento INSS e licença-maternidade: sai. Em Suspensão de Contrato, a pessoa nem aparece na planilha.
- Parte das faltas e dos atestados do cadastro, principalmente em fevereiro e outubro/2026, ficou com pontos na planilha. O histórico guarda o que foi pago; nos meses atuais, a conta segue o cadastro e o ajuste manual.
- **Dezembro/2026**, conferido com o print da planilha enviado pelo usuário (Pinheiros): férias, folga e banco de horas continuam na divisão; atestado e falta confirmada saem. É a regra em `fica_na_divisao()`.

### Etapa 4: premiação ✔ criada em 29/12/2026 (`20270128_folha_premiacao.sql`)
Começa em **janeiro/2027**. Até dezembro/2026 é histórico, sem regra. Cada mês aparece na aba assim que o prêmio dele é gravado em `resultado_mes` (`20270201_folha_premiacao_historico.sql`), e os indicadores de cada pessoa, assim que são gravados em `premio_mes` (`20270202_folha_premiacao_indicadores.sql`), sem mudar nada no banco.
- **`fechamento_folha.premio_regras`**: `competencia`, `unidade`, `valor_ponto`, `pct_min`, `pct_max`, `faltas_zera`, `atestados_desconta`, `atestados_zera`. PK nas duas primeiras. Os três limites são iguais em todas as unidades.
- **`fechamento_folha.premio_metas`**: `id`, `competencia`, `unidade`, `departamento`, `serie`, `ordem`, `nome`, `descricao`, `nivel` (Individual, Departamento, Unidade), `tipo` (desconto, bonus), `valor`, `automatica` (faltas, atestados, ped-min, ped-meta ou nulo). `serie` é a mesma em todos os meses: é por ela que mudar a regra chega aos próximos sem perder as marcações.
- **`fechamento_folha.premio_resultados`**: só o que foi marcado na tela: `competencia`, `meta_id`, `matricula` (nula quando a meta é do departamento), `resultado` (ok, nao, zera).
- **`fechamento_folha.meta_pedidos`**: `competencia`, `unidade`, `orcado`, `minimo`, `maximo`. Mínimo e máximo só quando fixados à mão. Aceita mês que ainda não foi aberto; recusa só o fechado.
- **`fechamento_folha.premio_mes`** (`20270202`): de onde saiu o prêmio, uma linha por pessoa e unidade: `competencia`, `matricula`, `unidade`, `cheio`, `descontos`, `bonus`, `zerado_por` e `metas`. Guarda o que veio da planilha, nos meses importados, e a foto do mês fechado aqui.
- **`fechamento_folha.premio_regra_historico`** ✔ (`20270205`): a regra que valia nos meses antigos, até dezembro/2026. **Só para consulta: nenhuma conta usa.** Uma linha por meta (`desconto` ou `bonus`, sempre com `departamento`) e uma por limite (`limite`, sempre com `chave`: `faltas_zera`, `atestado_desconta`, `atestado_zera`, `pedidos_faixa_1`, `pedidos_faixa_meio`, `pedidos_super_meta`, `pedidos_realizados` e `pedidos_budget`).
  - **Limite por departamento** (`20270214`): a linha sem `departamento` é o padrão da unidade; com `departamento`, ali aquela chave vale assim, no lugar do padrão. Só se grava quem foge do padrão, com a mesma `ordem` que a chave tem nele. A chave `pedidos` existe só como exceção: o departamento não usa as faixas de pedidos.
- **`fechamento_folha.premio_acrescimos`** ✔ (`20270204`): acréscimo no prêmio, lançado à mão: `competencia`, `matricula`, `unidade`, `valor`, `motivo`. Um por pessoa, unidade e mês, de janeiro/2027 em diante. Sem acréscimo, a linha não existe.
  - **Regra do usuário:** entra inteiro no total, mesmo para quem perdeu o prêmio, sem depender de metas nem de dias. Quem soma é `premio_pessoa()`: por isso já vem no `premio` de todas as abas, no arquivo da contabilidade e na foto do mês. Não somar de novo.
  - Se a pessoa troca de unidade no mês inteiro depois do lançamento, o valor sai da conta e aparece a pendência `Acréscimo fora da conta`. Lançado na unidade nova, o antigo some.
- **Quem recebe prêmio vem de Direitos** ✔ (diretriz do usuário, `20270209`): `dp_rh.colaborador_direitos`, com `direito = 'premio'` e `detalhes = {"recebe": true}` ou `{"recebe": false}`. O cargo diz só quantos pontos. Vale de janeiro/2027 em diante.
  - Quem não recebe vem com zero ponto em `equipe_mes()`: sai da Premiação e, se não tiver gorjeta nem lançamento, de Prêmio + Gorjeta. `pessoa_mes` continua com o ponto do cargo.
  - Vale o registro do último dia da pessoa naquela unidade no mês, para o mês inteiro. Quem ainda não tem registro nesse dia fica como está no cargo; registro que acabou sem outro = não recebe. Mês fechado lê a foto e não muda.
  - Quem entra em cargo com ponto é registrado sozinho, como quem recebe, pela `rotina_diaria()` (`registrar_direito_premio`). Quem já tem registro não muda.
  - Para mudar: `hc_direitos_salvar`, com `{matricula, direito: 'premio', inicio, detalhes: {recebe}}`. Fecha o registro aberto e abre outro, como no contrato. A aba Direitos do Headcount ainda não mostra o prêmio: `hc_direitos_listar` já devolve em `premio`, e `hc_direitos_historico(p_matricula, p_direito)` traz o histórico de um direito.
- **`criar_regra(competencia)`**, chamada pela `rotina_diaria()`: o mês novo copia a regra do anterior, sem as marcações. Janeiro/2027 começou com o valor do ponto de Cargos e Salários, limites 3, 3 e 4 e nenhuma meta: até a regra ser preenchida na página, o prêmio é o cheio.
- **`premio_pessoa(competencia)`**: a única conta do prêmio, uma linha por pessoa e unidade. As outras abas leem daqui. `equipe_mes()` e `ausencias_mes()` trazem a equipe e as ausências de todas as unidades, com as mesmas regras da gorjeta.
- **Para as próximas etapas:** `mes_padrao()` (mês que a aba abre), `etapa_aberta(competencia, etapa)` e `exigir_etapa_aberta(competencia, etapa)` (chamar no começo de toda gravação).
- Conferida com os 14 casos do pedido e, em pessoas inventadas, com a conta da página: nenhuma diferença.

### Etapa 5: lançamentos, envios e encargos ✔ criada em 30/12/2026 (`20270130_folha_lancamentos.sql`)
Os lançamentos são os recados que o RH envia à contabilidade, de janeiro/2027 em diante. Em cada tabela de recado, `envio` nulo = falta enviar, e `texto` = o que a contabilidade recebeu, gravado no envio. Item enviado não muda nem é excluído, nem direto na tabela.
- **`fechamento_folha.lancamento_tipos`**: `id`, `nome`, `grupo` (extras, descontos, adiantamentos), `sentido` (1 soma, -1 desconta; sai do grupo), `em_horas`, `entra_bch`, `tem_encargo`, `ordem`, `ativo`.
  - Iniciais: Banco de horas (em horas), Hora extra, Feriado trabalhado, Bonificação, Reembolso, Desconto de horas, Desconto de uniforme, Desconto de falta, Outro desconto, Adiantamento. **Feriado trabalhado** está desativado: vem sozinho da página Feriados.
  - `entra_bch` = aparece também em Prêmio + Gorjeta: com `tem_encargo`, em banco de horas; sem, em bonificação. Hoje, só Banco de horas e Bonificação.
  - **Tipo já usado não muda** de nome, grupo nem efeito: a tabela não tem trava de mês, e a lista de lançamentos de um mês fechado lê o nome dela. Para mudar, criar outro tipo e desativar o antigo.
- **`fechamento_folha.lancamentos`**: `id`, `competencia`, `matricula`, `tipo_id`, `minutos` e `horas_mes` (só banco de horas), `valor` (maior que zero), `obs`, `envio`, `texto`.
  - **Banco de horas (regra do usuário, 30/12/2026):** não entra sozinho. As horas a pagar são digitadas na coluna BCH de Prêmio + Gorjeta e viram um lançamento do tipo `banco`.
  - **Valor** = salário da pessoa ÷ horas mensais do contrato × 1,5 × horas, arredondado só no fim. Até o envio, acompanha o salário e o contrato; no envio, fica gravado. Para a contabilidade vão só as horas.
  - **Contrato (decisão do usuário, 30/12/2026):** as horas mensais de cada pessoa ficam só na aba Direitos do Headcount, e a Folha lê de lá. São 210 para todos, menos estagiário, aprendiz e os contratos de 150. PJ não tem horas: a gravação é recusada. Não criar outra tabela para isso.
  - Vale o contrato do último dia da pessoa naquela unidade, no período. Se ele ainda não tinha começado, vale o primeiro que começa depois. Quem não está na aba Direitos: 210, ou 150 para estagiário e aprendiz, pelo cargo. A jornada do RHID não conta mais.
  - **Salário (decisão do usuário, 30/12/2026):** Cargos e Salários guarda o de 210 horas. Quem tem contrato menor recebe proporcional: salário × 150 ÷ 210, em centavos. Assim a hora vale o mesmo que a de quem faz 210 no cargo. Estagiário e aprendiz ficam com o salário do cargo, que já é o deles. As horas e o salário saem juntos de `equipe_mes()` e valem para o fixo e o banco de horas (`20270131_folha_contrato_e_banco_de_horas.sql`).
  - **Saldo** (`banco_horas_mes`): o do RHID no último dia do período ou, antes dele, no último dia carregado, menos o que já foi enviado no mês e o que a página pagou antes e ainda não teve baixa no RHID (`horas_sem_baixa`). `saldo` é o que dá para pagar: nunca negativo, e zero para quem foi desligado no período, que recebe na rescisão. Também saem as horas de feriado que a folha paga e que o RHID ainda não tirou do saldo (`feriado_sem_baixa`), para não pagar as mesmas horas duas vezes. `saldo_real` é a mesma conta sem esses limites, para mostrar na janela.
  - **Baixa no RHID:** com data depois do fim do período pago e registrada em até 7 dias. Fora disso, a página continua descontando essas horas do saldo. Baixa com os mesmos minutos de um feriado pago não conta como banco de horas.
- **Feriado trabalhado (regra do usuário, 31/12/2026; de janeiro/2027 em diante):** não se lança. Vem de `dp_rh.feriados_horas`: feriados do período com `decisao = 'Pagamento'`. Não criar outro lugar para digitar feriado na Folha.
  - **Valor** = salário da pessoa ÷ horas do contrato em Direitos × 2 × horas. O divisor é o mesmo do banco de horas, com a mesma vigência: **não é 220 fixo**. As horas do mês somam primeiro e são arredondadas em centésimos (7h33 = 7,55), como a folha faz.
  - A folha de outubro e novembro/2026 dividiu por 220: a conta daqui dá uns 5% a mais. Para a contabilidade vão só as horas.
  - **Sem decisão não segura o fechamento** (decisão do usuário, 31/12/2026): fica fora daquele mês. **Decidido depois de o mês fechar,** entra no primeiro mês aberto, com o salário e o contrato desse mês (`feriado_dias`). O que já foi pago está em `pagamento_mes.partes[].feriados`, com o dia e os minutos, e não volta, mesmo que mudem a decisão ou as horas. Mudar de Pagamento para Folga depois de pago não desconta nada.
  - Cada feriado fica na unidade em que a pessoa estava no dia; o atrasado, na de agora. Quem saiu no período recebe na rescisão: fica fora.
  - **Sem horas de contrato (PJ):** não entra e aparece nas pendências com o nome. Quem ainda não tem contrato em Direitos vale 210, ou 150 para estagiário e aprendiz, como no banco de horas.
  - Entra em `extras` no Fechamento e na coluna Feriado de Prêmio + Gorjeta, fora do total recebido e dos encargos.
  - **Recado:** "Feriado trabalhado 100% 7:33" no primeiro envio e "Alterar feriado trabalhado para…" a cada mudança depois disso; 0:00 = não pagar mais. O que foi enviado fica em `correcoes`, com `campo = 'feriado'`: só o envio grava.
  - Ao fechar, horas e valor ficam em `resultado_mes`. Mudar a página Feriados depois não mexe no mês.
  - **Estagiário não recebe** (decisão do usuário, 31/12/2026), mesmo marcado como Pagamento: é pelo cargo (`feriado_recebe`). Aparece nas pendências, e as horas continuam no banco de horas dele. Contratado depois na mesma matrícula, o feriado de quando era estagiário continua fora: vale o cargo da foto do mês em que o feriado caiu.
- **Quem é PJ não recebe** lançamento, correção nem desconto de admissão (gatilho `travar_fora_da_folha`): está fora do Fechamento (Etapa 6). O que já existia pode ser excluído, e precisa ser, antes de gerar o arquivo.
- **`fechamento_folha.correcoes`**: `id`, `competencia`, `matricula`, `campo` (cargo, unidade, depto, cc, salario, vt, outro; e feriado, que só o envio grava), `de`, `para`, `obs`, `envio`, `texto`. Só recado: **não altera o cadastro**. Só uma por pessoa e campo a enviar de cada vez.
- **`fechamento_folha.admissao_descontos`**: `competencia`, `matricula`, `assistencial`, `vale_refeicao`, `vale_transporte`, `envio`, `texto`. Só quem teve um desconto desmarcado ou já foi enviado. Os outros admitidos no período aparecem com os três marcados.
- **`fechamento_folha.envios`**: `competencia`, `numero`. PK nas duas. `atualizado_em` e `atualizado_por` dizem quando e quem gerou.
- **`fechamento_folha.premio_enviado`**: `competencia`, `matricula`, `envio`, `valor`, `texto`. O prêmio que a contabilidade tem de cada pessoa. É gravado em todo envio, a partir do primeiro com a Premiação concluída; daí em diante, se a conta mudar, entra "Alterar valor de premiação para…" no próximo.
- **`fechamento_folha.encargos`** ✔ criada (`20270129_folha_premio_gorjeta.sql`): `vigente_desde` (PK), `fgts`, `inss`. Inicial: 8% e 26,8%. Vale do período que termina nesta data ou depois. Não aceita data que mude mês fechado.

### Etapa 6: resultado, fechamento e histórico (fechamento ✔ criado em 30/12/2026, `20270203_folha_fechar_mes.sql`)
- **`fechamento_folha.resultado_mes`** (a "foto") ✔ criada (`20270123_folha_resultado_mes.sql`): `competencia`, `matricula`, `unidade`, `nome`, `departamento`, `cargo`, `ponto_gorjeta`, `gorjeta`, `admissao`, `demissao`, `origem` (`calculado` ou `importado`). PK em `competencia + matricula + unidade`.
  - **Prêmio de antes de janeiro/2024 (`20270228`):** só `ponto_premio` e `premio`, sempre os dois juntos; `dias`, `dias_periodo`, `bonificacao` e `feriado_minutos` ficam vazios, porque não existem. A linha que já tem a gorjeta recebe o prêmio **uma vez só**, sem mudar mais nada, e trava de novo; quem só tem prêmio entra em linha nova, e não aparece na aba Gorjeta. O mês aparece na Premiação assim que tiver prêmio, sem indicadores nem regra.
  - **O que faltava de antes de janeiro/2024 (`20270303`):** `banco_horas` e `feriado` (só o valor), de abril/2018 em diante, e `mes_pct`, de junho/2020 a dezembro/2023. **Cada campo vazio recebe valor uma vez só e trava**; o que já está gravado não muda nem sai.
    - `mes_pct` é o % do mês como está na planilha, em número (96.77, e pode passar de 100). Não usa `dias`, que é inteiro, não passa do período e aparece na Premiação. De janeiro/2024 em diante fica vazio: lá o % é `dias` sobre `dias_periodo`.
    - Quem só tem banco de horas ou feriado no mês entra em linha nova, com `ponto_gorjeta`, `gorjeta`, `ponto_premio` e `premio` zero. Assim não aparece nas abas Gorjeta e Premiação.
    - Nove linhas com gorjeta zero receberam a gorjeta que a folha pagou, com o ponto quando havia: seis (`20270303`) e três (`20270304`). Nenhuma outra linha zerada aceita gorjeta. Duas de abril/2018 foram abertas (`20270305`) e fechadas sem uso (`20270307`): a gorjeta delas já está na linha Extras (`99999`) daquele mês.
    - **Gorjeta sem ponto (`20270304`):** só antes de janeiro/2024, quando a folha mostra o valor e a planilha não traz a pessoa. `ponto_gorjeta` fica zero e quer dizer *desconhecido*. Na aba Gorjeta a pessoa aparece com o valor e `pontos` nulo; na Evolução não entra na pontuação.
    - A data de saída não se grava nesses meses: é automática.
  - **Gorjeta de abril/2018 a dezembro/2023** (`20270216`): importada direto no banco, só com a gorjeta (`origem = 'importado'`; prêmio, dias, banco de horas, bonificação e feriado vazios). Nesses meses a tabela só aceita linha nova: **depois de gravada, não muda nem sai**; só recebe o que ainda está vazio, como nos itens acima. Leem `folha_gorjeta` (`20270219`) e `folha_premio_gorjeta` (`20270306`). Se um dia os extratos desses anos entrarem na Evolução, os pontos da gorjeta daqui aparecem nela.
- **`fechamento_folha.gorjeta_encargos_historico`** ✔ (`20270217`): os encargos da gorjeta de abril/2018 a dezembro/2023, **como estão nas planilhas da época**: `decimo_terceiro`, `ferias` (o 1/3), `fgts`, `inss`, `contribuicao_sindical` e `total`. Mesma chave de `resultado_mes`, e só de quem tem a gorjeta gravada lá. Nada é calculado: campo que a planilha não traz fica nulo, e o `total` não inclui o INSS e já desconta a contribuição sindical: por isso é o único que pode ser negativo (`20270218`). Só aceita linha nova: não muda nem sai (`travar_historico()`).
  - Colunas da `20270129`: `ponto_premio`, `dias`, `dias_periodo`, `premio`, `banco_horas`, `bonificacao`. Entram as seis juntas. Só podem faltar nos meses importados, até a planilha do prêmio chegar.
  - Colunas da `20270208`: `feriado` (valor pago) e `feriado_minutos` (horas pagas, em minutos). Nascem vazias. Até dezembro/2026 vêm da folha; de janeiro/2027 em diante, da página Feriados, gravadas ao fechar o mês (Etapa 5).
  - FGTS e INSS não são guardados: saem de `encargos`, pela vigência.
  - Mês aberto: calcula na hora. Ao fechar: grava a foto. Mês fechado: lê só a foto.
  - Quem trocou de unidade tem uma linha em cada.
  - `departamento`, `cargo` e `ponto_gorjeta` são os daquele mês. `demissao` é a do contrato, mesmo que tenha sido depois do mês; vazia = a pessoa não saiu.
  - Matrícula `99999` = extras: parte da gorjeta que não é de uma pessoa, por isso sem admissão.
- **`fechamento_folha.conferencias`** ✔: `competencia`, `matricula`, `total_conferido`. Se o total de agora for outro, a pessoa aparece como "Mudou, rever".
- **`fechamento_folha.pagamento_mes`** ✔ (uma linha por pessoa, gravada ao fechar): `competencia`, `matricula`, `nome`, `unidade` em que terminou o mês, `departamento`, `cargo`, `admissao`, `demissao`, `dias`, `dias_periodo`, `salario`, `fixo`, `gorjeta`, `premio`, `extras`, `descontos`, `adiantamentos`, `total` e `partes` (uma entrada por unidade).
- **`fechamento_folha.premio_mes`** (Etapa 4) recebe, ao fechar, o resultado final de cada meta, automático ou marcado, com o valor e o detalhe.
- **`presenca_dia`** ganhou `motivo` e guarda, ao fechar, todas as exceções do mês, com a origem (`ausencias`, `ferias`, `escala`, `cadastro`, `manual`). Folga, férias e licença ficam com os pontos: a pessoa continua na divisão.
- **Fechar o mês (`folha_fechar`), nesta ordem e tudo ou nada:** trava a linha do mês, para ninguém lançar ao mesmo tempo; confere período, meses anteriores e etapas; lê a conta inteira de uma vez (`retrato`); grava `presenca_dia`, `resultado_mes`, `premio_mes` e `pagamento_mes` (`gravar_foto`); lê de novo e compara: se algo sair diferente da tela, desfaz; confere itens a enviar, conferências e total; e, por último, marca `fechada`.
  - Leva alguns segundos. O limite da página é 8, e a função tem o seu, de 60 (`set statement_timeout`).
  - Só de janeiro/2027 em diante e um mês depois do outro. Os meses importados não fecham pela página.
  - **Mês fechado mostra sempre o mesmo**, em todas as abas, mesmo que depois mudem cadastro, cargo, contrato, absenteísmo, férias, escala, regra ou desligamento. Não reabre. As pendências somem: não há mais o que acertar.
  - Troca de unidade que chega depois de o mês fechar vale a partir do primeiro dia aberto. `lotacoes` também recusa mudança que alcance um mês fechado (`travar_lotacao_fechada`).
  - Se a foto não sair igual à tela, a recusa diz o nome de quem conferir no cadastro. Se a regra de uma tabela recusar, diz qual regra.
- **PJ (decisão do usuário, 30/12/2026):** quem é PJ na aba Direitos não aparece no Fechamento, nos KPIs nem nos Lançamentos. Nas outras abas nada muda: se tem pontos, segue em Premiação e em Prêmio + Gorjeta. Quem deixa de ser PJ no meio do período entra só com os outros dias (`dias_folha`).
- Importar os meses anteriores da planilha direto no banco, com `origem = 'importado'`. O arquivo não vai para o repositório.
  - ✔ **Gorjeta** de janeiro/2024 a novembro/2026 (22/12/2026), conferida linha por linha, e de dezembro/2026 (29/12/2026).
  - **Campo que falta na planilha (decisão do usuário):** comparar o mês anterior com o seguinte e ver qual faz sentido para aquele mês. Nunca copiar o cadastro de hoje. Se o cargo mudou, valem os pontos do cargo novo; a prova é gorjeta ÷ valor do ponto do mês.
  - Quem recebeu zero e só foi admitido depois do fim do período não entra.
  - ✔ **Apuração do dia** (`presenca_dia`), dos mesmos meses. A planilha só mostra a cor da célula: o motivo vem, nesta ordem, da data de admissão e demissão, da ausência registrada naquele dia (valendo a devolutiva do líder), da cor e dos dias e meses vizinhos.
  - Refeita no banco, a conta dia a dia dá o valor pago a cada pessoa em 46 dos 57 fechamentos (mês × unidade). Os outros 11: maio e junho/2024 (divisão separada por departamento), novembro/2026 nas duas unidades (explicado abaixo) e sete em que só uma a três pessoas receberam valor diferente da conta. Vale sempre o que foi pago, em `resultado_mes`.
  - **Novembro/2026 fecha ao centavo, pessoa por pessoa:** (soma dos dias + parte da provisão) × fator das rescisões. O fator redistribui entre os ativos a diferença entre a gorjeta calculada de quem saiu e a que foi paga na rescisão. Ainda não há onde lançar esse valor pago.
  - Prêmio, banco de horas e bonificação: dezembro/2026 gravado em 30/12/2026. Faltam os meses até novembro/2026.

### Etapa 7: funções da página

| Função em `tata_plus` | Uso | Botão exigido |
|---|---|---|
| `folha_competencias()` | Filtro e situação dos meses | — |
| `folha_faturamento(competencia)` | Aba Faturamento | — |
| `folha_gorjeta(competencia)` ✔ | Aba Gorjeta | — |
| `folha_premiacao(competencia)` ✔ | Aba Premiação, todas as unidades | — |
| `folha_premio_gorjeta(competencia, meses)` ✔ | Aba Prêmio + Gorjeta: o mês pedido e os anteriores, 13 no total se não disser quantos | — |
| `folha_fechamento(competencia)` ✔ | Lançamentos, Fechamento e KPIs, de janeiro/2027 em diante | — |
| `folha_faturamento_salvar` | Lançar faturamento | `lancar-faturamento` |
| `folha_gorjeta_salvar(unidade, data, valor)` / `_excluir(unidade, data)` ✔ | Gorjeta do dia | `nova-gorjeta` / `excluir-gorjeta` |
| `folha_gorjeta_diferenca_salvar(competencia, unidade, valor, motivo)` ✔ | Diferença da gorjeta no mês; valor e motivo vazios apagam | `nova-gorjeta` |
| `folha_presenca_salvar(matricula, unidade, data, codigo)` ✔ | Presença de um dia; sem código, volta ao automático | `editar-presenca` |
| `folha_regra_salvar(competencia, dados)` ✔ | Regra e orçamento de pedidos | `editar-regra-premio` |
| `folha_premio_marcar(competencia, meta_id, matricula, resultado)` ✔ | Resultado da meta | `editar-premio` |
| `folha_premio_acrescimo_salvar(competencia, matricula, unidade, valor, motivo)` ✔ | Acréscimo no prêmio | `editar-premio` |
| `folha_banco_horas_salvar(competencia, itens)` ✔ | Horas a pagar, da coluna BCH de Prêmio + Gorjeta | `novo-lancamento` |
| `folha_lancamento_salvar(competencia, matricula, tipo, valor, minutos, obs)` / `_excluir(id)` ✔ | Lançamentos | `novo-lancamento` / `excluir-lancamento` |
| `folha_correcao_salvar(competencia, matricula, campo, para, obs)` / `_excluir(id)` ✔ | Correções de cadastro | `novo-lancamento` / `excluir-lancamento` |
| `folha_admissao_salvar(competencia, matricula, assistencial, vale_refeicao, vale_transporte)` ✔ | Descontos da admissão | `novo-lancamento` |
| `folha_envio_gerar(competencia)` ✔ | Arquivo da contabilidade: numera, marca os itens e devolve as linhas | `exportar-csv` |
| `folha_conferir(competencia, itens)` ✔ | Conferência de uma ou de várias pessoas | `conferir-fechamento` |
| `folha_etapa(competencia, etapa, concluida)` ✔ | Concluir ou reabrir etapa | `concluir-etapa` |
| `folha_fechar(competencia, total)` ✔ | Fechar o mês | `fechar-mes` |

A permissão `orcamento-pedidos`, sem uso, foi apagada com a Etapa 4.

**Como a página grava a Premiação:**
- `folha_regra_salvar` grava só o que vier, no mês e nos próximos em aberto. Qualquer erro desfaz tudo e volta como uma frase pronta para a tela. Além do botão, exige ver os valores da Folha.
- Em cada departamento enviado, `metas` é a **lista nova inteira**, na ordem da tela: com `id`, a meta continua e mantém as marcações; sem `id` (ou com um que não existe), é nova; a que não vier sai; `[]` tira todas. Os descontos somam 100% ou não há desconto.
- `automatica`: vazia = marcada na tela; sem a chave, fica como estava. Faltas e atestados viram Individual, e pedidos, Unidade.
- `pedidos[]` com `orcado` vazio ou zero apaga o orçamento daquele mês.
- `folha_premio_acrescimo_salvar`: grava ou troca; `valor` zero tira. `motivo` é opcional, com até 200 letras. Exige ver os valores e a etapa Premiação aberta. A pessoa precisa estar na Premiação daquele mês e unidade e na equipe de quem lança.
- `folha_premio_marcar`: `zera` só em desconto automático. Pedidos não se marcam. Meta de departamento exige que todos dele sejam da equipe de quem marca (RH e admin marcam qualquer uma).

**Como a página grava os Lançamentos:**
- Lançar, corrigir e excluir: só gente da equipe de quem está logado (RH e admin, todos), com a etapa Lançamentos e o mês abertos.
- `folha_banco_horas_salvar`: `itens` = `[{ "matricula", "minutos" }]`. Troca o que estava escolhido e não enviado; 0 retira. Grava todos ou nenhum. Recusa acima do saldo, cargo sem salário, PJ e pessoa desligada no período.
- `folha_lancamento_salvar`: `tipo` é o `id` de `tipos[]`. Banco de horas usa só `minutos`, com as mesmas recusas, e soma ao que já estava escolhido; os outros, só `valor`.
- `para` do salário é um número com ponto (`2750.50`). Corrigir salário exige ver os valores da Folha. No vale-transporte, `Não descontar` ou `Descontar`. Em Outro recado, `obs` é obrigatória.
- `folha_envio_gerar` devolve `{ "numero", "itens" }` e leva todas as unidades. Por isso exige o botão, ver os valores e ser RH ou admin. Funciona com a etapa concluída, mas não com o mês fechado. Recusa se alguém tem mais horas a pagar que saldo, porque o que foi enviado não volta. Para baixar de novo, usar os `itens` da leitura com aquele `envio`.
- Admissão já enviada não muda: usar a correção Outro recado.

**Como a página confere, conclui e fecha:**
- `folha_conferir`: `itens` = `[{ "matricula", "total" }]`, com o total que está na tela. Se o de alguém já mudou, recusa e ninguém é conferido. O líder confere só a própria equipe. Exige ver os valores da Folha.
- `folha_etapa`: `etapa` é `gorjeta`, `premiacao` ou `lancamentos`. Só RH e admin, porque vale para todas as unidades. Concluir recusa com o texto de `etapas[].falta`; reabrir, só com o mês aberto.
- `folha_fechar`: só RH e admin, com o botão e os valores. `total` é o da tela e pode faltar: aí vale a conferência de cada pessoa. A partir do dia seguinte ao fim do período.
- As recusas voltam como uma frase pronta para a tela.

**Uma conta só** (`20270129`): o valor de cada pessoa sai de uma função interna, por mês e unidade, e é o mesmo em todas as abas. Em mês gravado, elas leem a foto.
- `gorjeta_pessoa(competencia)`: soma dos dias + repique + provisão, arredondada só no fim. A sobra de centavos vai para a última pessoa da unidade. Conferida com dezembro/2026: a conta dá o valor pago em todas as pessoas.
- `premio_pessoa(competencia)`: o prêmio (Etapa 4).
- `dias_pessoa(competencia)`: os dias que contam, sem INSS, suspensão de contrato e licença-maternidade.
- `variavel_pessoa(competencia)`: junta gorjeta, prêmio, banco de horas e bonificação. Os dois últimos vêm dos lançamentos, divididos pelos dias em cada unidade.
- `pagamento_pessoa(competencia)`: o que cada pessoa recebe, uma linha por pessoa, na unidade em que terminou o mês. Sem os PJ.
- `dias_folha(competencia, matricula)`: quem está na folha e quantos dias, sem os dias como PJ.
- `banco_horas_mes(competencia, matricula)`: saldo para pagar, saldo real, horas a pagar e enviadas, contrato e valor da hora de cada pessoa. `lancamentos_mes(competencia)`: os lançamentos com o valor de agora.
- `itens_mes(competencia, com_valores)` e `situacao_etapas(competencia)`: os recados com o texto do arquivo e o que falta para concluir cada etapa.

**O acréscimo em `folha_premiacao`** (`20270204`): cada item de `pessoas[]` traz `acrescimo` (zero quando não há) e `acrescimo_motivo`, os dois nulos para quem não vê os valores. `premio` já vem com ele. Na raiz, `acrescimo_editar`: se quem está logado pode lançar naquele mês.

**O que `folha_premiacao` devolve nos meses importados** (`20270201`; as chaves são as mesmas dos outros meses):
- `calculado`: falso. É por ele que a tela sabe que não há regra nem edição. De janeiro/2027 em diante, verdadeiro, mesmo com o mês fechado.
- `detalhado` (`20270202`): verdadeiro quando há os indicadores de cada pessoa. Falso = o mês só tem o valor pago. De janeiro/2027 em diante, sempre verdadeiro.
- `meses[]`: de janeiro/2027 em diante e todo mês anterior com prêmio gravado. Mês sem prêmio gravado não vem na lista, e pedir por ele é recusado. Sem mês pedido, a aba abre no de sempre (`mes_padrao()`).
- `regra_historica[]` (`20270206`): as linhas de `premio_regra_historico` do mês, de junho/2024 em diante, sem o budget. Nos limites, `chave` diz qual é, e `departamento` vazio = padrão da unidade. Os R$ vêm nulos para quem não vê valores.
- `meses[].premio_nota` (`20270302`), aqui e em `folha_premio_gorjeta`: a frase do `*` ao lado do mês, ou nulo. Existe no mês que tem o indicador `Prêmio (sem tributação)` em `premio_mes` (hoje, só novembro/2026: folha complementar, fora das metas). O valor da frase é a soma das pessoas que quem abriu a página vê, e só para quem vê valores (`premio_notas`).
- `controle_vendas[]` (`20270207`): os pedidos de cada mês contra as metas, por unidade. Desde `20270227`, vêm todos os meses com pedidos até o fim do ano pedido, e não só o ano e o anterior. Nos meses antigos, sai só das linhas sem departamento. Antes de 2024 não há planilha do prêmio: vêm só os `pedidos`, do Faturamento, com `budget`, `minimo`, `meta` e `supermeta` nulos; um mês mais antigo que entrar no Faturamento aparece sozinho. De setembro/2024 em diante, os pedidos da planilha não são os mesmos do Faturamento (no Itaim, são menores): de setembro a dezembro/2024, o % ano x ano do Itaim compara as duas fontes.
- `pessoas[]`: quem tinha ponto de prêmio ou recebeu, uma linha por unidade, com `pontos` e `premio`. `falta_apurar` falso. Sem os indicadores da pessoa: `cheio`, `descontos`, `bonus` e `zerado_por` nulos e `metas` vazia. `dias` e `dias_periodo` são os da importação: em dezembro/2026, 30 de 30 para todos.
- `unidades[]`: as que têm gente no prêmio, com `valor_ponto`, `pct_min` e `pct_max` nulos. `departamentos[].metas[]`: uma por indicador que alguém do departamento tem, na ordem da planilha, só com `id`, `nome`, `tipo` e `ordem`; peso (`valor`), `descricao`, `nivel` e `automatica` nulos. O `id` liga a coluna a `pessoas[].metas[].meta_id` e só vale dentro da resposta. `limites` nulo, `pendencias` vazia, `editar` e `editar_regra` falsos.

**Como gravar os indicadores de um mês importado** (`premio_mes`; quem importa a planilha grava, depois do prêmio em `resultado_mes`):
- Uma linha por pessoa e unidade. `cheio`: o prêmio antes dos descontos. `descontos` e `bonus`: os totais em R$. `zerado_por`: nulo, ou o motivo de quem perdeu tudo.
- `metas`: lista com `ordem` (a da planilha), `nome`, `tipo` (`desconto`, `bonus`), `resultado` (`ok`, `nao`, `zera`), `valor` (R$, até duas casas) e `detalhe` (opcional: o número ou o texto da planilha, como `82%`). Indicador que não vale para a pessoa não entra na lista.
- Só o desconto `nao` e o bônus `ok` têm valor maior que zero. Bônus que não foi pago: `nao`, com zero. Nada de R$ nos textos: eles aparecem para quem não vê valores.
- O banco confere ao fim da gravação e recusa o que não fecha ao centavo: soma dos indicadores = `descontos` e `bonus`; (`cheio` − `descontos` + `bonus`) × `dias` ÷ `dias_periodo` = `premio` pago, ou zero com `zerado_por`. Sobrou um centavo de arredondamento: acertar no maior desconto. Para corrigir o valor pago e o detalhe, mudar os dois na mesma gravação.
- Exemplo inventado de `metas`: `[{"ordem": 1, "nome": "Produtividade", "tipo": "desconto", "resultado": "nao", "valor": 40, "detalhe": "82%"}, {"ordem": 2, "nome": "EPI", "tipo": "desconto", "resultado": "ok", "valor": 0}]`

**O que `folha_premio_gorjeta` devolve:**
- `linhas[]`: uma por pessoa, unidade e mês. Entra quem tem pontos de gorjeta ou de prêmio, de todas as unidades, e as extras (`99999`). `pontos` são os do prêmio.
- Mês importado que ainda só tem a gorjeta: `meses[].completo` falso e `pontos`, `premio`, `banco_horas` e `bonificacao` nulos. A média dos meses anteriores sai menor até o histórico do prêmio entrar.
- Banco de horas e bonificação do mês aberto vêm dos lançamentos. Quem não tem pontos entra na lista quando recebe um dos dois.
- `linhas[].feriado` e `linhas[].feriado_minutos`: o feriado pago à pessoa no mês, separado do banco de horas e fora do `total` e dos encargos. No mês aberto, a conta de agora; no fechado e no histórico, o que está gravado. Nulos para quem não tem feriado e para quem não vê valores; `feriado` nulo com minutos = cargo sem salário. Quem só tem feriado também ganha linha.
- `banco_horas`: só no mês aberto, de janeiro/2027 em diante (senão, nulo). Traz `editar`, `saldo_em` (dia do saldo) e `pessoas[]`, com `matricula`, `saldo`, `saldo_real`, `pagar` e `enviado` em minutos, `horas_mes`, `demissao`, `salario` e `valor_hora` (já com os 50%, sem arredondar).
  - Traz todos do mês, mesmo sem horas a pagar: a célula BCH abre sempre a mesma janela.
  - `saldo` é o limite do que dá para pagar; vem sem o `enviado` e ainda com o `pagar`. `saldo_real` é o que se mostra: pode ser negativo, e nulo quando o RHID não tem banco de horas da pessoa.
  - `demissao`: só de quem saiu até o fim do período. O saldo é pago na rescisão.
  - Sem ver os valores, ou com o cargo sem salário: `salario` e `valor_hora` nulos. PJ: `horas_mes` e `valor_hora` nulos.
- `meses[]` traz todos, com `fgts` e `inss` em %: a página aplica no total da unidade, só sobre gorjeta e banco de horas.
- `total_meses`: quantos existem até o mês pedido, para o "Ver mais".
- **`linhas[].demissao` (`20270308`):** vem de `fechamento_folha.saidas()`, em todos os meses. A ordem: a saída `Normal` mais recente de `dp_rh.demissoes`; sem ela, o cadastro; sem ele, a data guardada em `folha_evolucao_matriculas`; e, de janeiro/2024 em diante, a da foto. Data incluída ou corrigida em Demissões aparece sozinha.
  - Quem está **ativo** no cadastro e tem linha em Demissões virou PJ: continua na empresa, e a data vem nula.
  - Só esta aba usa `saidas()`. A Evolução ainda lê do cadastro e de `folha_evolucao_matriculas`.
- **Meses de antes de janeiro/2024 (`20270306`):** vêm à parte, em `meses_anteriores[]`, em toda resposta, com os campos de `meses[]` e `fgts` e `inss` nulos. As linhas deles só vêm quando o mês pedido é um deles: para continuar o histórico, pedir `'2023-12'`. `p_meses` conta só os meses gravados.
  - São uma foto: o que não existe vem nulo, e `total` soma só o que existe. `completo` falso: o mês só tem gorjeta.
  - Cada linha traz a mais `ponto_gorjeta`, `mes_pct` (o % da planilha, no lugar de `dias` ÷ `dias_periodo`) e `encargos` (`fgts` e `inss` da gorjeta, em R$, como na planilha).
  - Só `demissao` é de hoje, e não da época (item abaixo).
  - `transferencias` vem vazia, e as extras (`99999`) vêm como nos outros meses.

**O que `folha_fechamento` devolve:** `competencia`, `ve_valores`, `editar`, `enviar`, `conferir`, `concluir`, `fechar`, `meses[]`, `etapas[]`, `tipos[]`, `envios[]`, `pessoas[]`, `itens[]`, `historico[]` e `pendencias[]`.
- `enviar`: se quem está logado pode gerar o arquivo. `editar` vale para lançar, corrigir e mudar a admissão. `conferir`, `concluir` e `fechar`: se pode usar cada botão. No mês fechado, todos falsos.
- `pessoas[].partes[].premio` já vem com o acréscimo; `premio_acrescimo` mostra quanto dele é acréscimo.
- `pessoas[].dias` são os dias na empresa, para o fixo. `pessoas[].partes[].dias` são os que contam para o prêmio, e `presentes`, os que entraram na divisão da gorjeta.
- `pessoas[].partes[].departamento` é o da pessoa naquela unidade. `zerado_texto` (`20270301`) é o `zerado_por` por extenso, só em quem zerou: a contagem, nas metas automáticas (`2 faltas e 1 suspensão`, `4 dias de atestado nos últimos 60 dias`), ou o nome da meta, quando foi marcada à mão como "Perde tudo"; demissão repete o `zerado_por`. Mais de um motivo, juntos por " e ", na ordem das metas. Nunca traz R$. A foto do mês fechado guarda os dois. O botão de copiar o texto é `copiar-premio-zerado`, só para administrador até ser liberado.
- `pessoas[].saldo_minutos` é o que ainda dá para lançar, já sem as horas a pagar. `horas_mes` e `valor_hora` são os mesmos de Prêmio + Gorjeta.
- `pessoas[].feriado` e `pessoas[].feriado_minutos`: a parte dos `extras` que é feriado. `pessoas[].partes[].feriados[]` diz quais são, com `data` e `minutos`; data antes do início do mês = decidido depois de o outro mês fechar. Nada disso vem para quem não vê valores.
- `itens[]` com `origem = 'feriado'` são automáticos: não se excluem nem se editam. `minutos` e `valor` só vêm no que falta enviar.
- `itens[]`: primeiro o que falta enviar, com `colaborador` e `obs`. Sem ver os valores, os R$ vêm nulos e o texto sai com `•••`.
- `pendencias[]`: `Sem salário` (cargo sem salário em Cargos e Salários: até ser preenchido, o fixo sai zero e não dá para pagar banco de horas) e `Banco de horas` (o saldo caiu depois da escolha ou a pessoa foi desligada), `Feriado sem decisão` (uma linha por feriado e unidade, com a quantidade de pessoas) e `Feriado fora da folha` (está como Pagamento, mas a pessoa é PJ ou estagiária).
- `conferencia`: `pendente`, `conferido` ou `mudou` (o total mudou depois de conferido).
- `historico[]`: total por mês, unidade e departamento, de janeiro/2027 em diante. Mês fechado sai da foto.

**`folha_faturamento`:** mês em que só existe a retenção copiada não vem em `numeros`, para a aba não abrir em um mês vazio. Os números de antes de janeiro/2024 vêm em `numeros` como os outros; a lista desses meses vem à parte, em `meses_anteriores[]` (`competencia`, `inicio`, `fim`), e não em `meses[]`, para não virarem opção de mês na página. `lancaveis[]` (`competencia`, `inicio`, `fim`) são os meses que a janela de lançar pode oferecer (`20270220`).

**O que `folha_gorjeta` devolve desde a Etapa 2** (nada do que já existia mudou de nome):
- `calculado`: mês com a conta feita aqui, aberto ou já fechado. Falso só nos importados da planilha. Desde a `20270129`, `pessoas[].gorjeta` traz o total também nesse caso, com a sobra de centavos: é o número a mostrar.
- `meses[]` traz também `fgts` e `inss` em %, os que valiam no fim do período, de `encargos`: a mesma regra de `folha_premio_gorjeta` (`20270212`). A tela não deve ter esses números escritos nela.
- `meses_anteriores[]` (`20270219`): os meses antes de janeiro/2024 com gorjeta gravada, com `competencia`, `inicio`, `fim`, `fgts` e `inss`, fora de `meses[]`. Nesses meses a resposta é uma foto: `pessoas[]` com o que foi gravado na época, e `dias`, `excecoes` e `pendencias` vazios. Não há presença: a tela não deve supor que todos vieram. `fgts` e `inss` são nulos enquanto `encargos` começar em 2024: o que se mostra é o gravado em cada pessoa.
- Só nos meses antigos, `pessoas[].encargos` (`decimo_terceiro`, `ferias`, `fgts`, `inss`, `contribuicao_sindical` e `total`, como em `gorjeta_encargos_historico`; `total` pode ser negativo) e `totais[]`, por unidade, com a soma de `pontos`, `gorjeta` e dos seis campos. A tela não soma nem calcula. Os dois são nulos para quem não vê valores, e campo sem nenhum valor vem nulo, não zero.
- `editar_presenca`: se quem está logado pode mudar a presença naquele mês.
- `pessoas[]` vem por departamento, em ordem alfabética, e depois por nome: a página mostra os departamentos na ordem em que chegam.
- `excecoes[].origem` (`ausencias`, `ferias`, `escala`, `manual`, `importado`) e `excecoes[].motivo`. `pontos` maior que zero = a pessoa continua na divisão.
- `pendencias[]`: `tipo`, `unidade`, `nome`, `texto`.
- `unidades[].provisao` (antes da retenção) e `pessoas[].provisao` (a parte de cada um, já sem a retenção): só o adiantamento de novembro/2026. `gorjeta` já vem com ela.
- `dias[].valor` já vem com o desconto do dia, e `dias[].desconto` diz quanto saiu. `unidades[].desconto` é o desconto do mês (negativo, antes da retenção). `lancados[]` traz sempre o valor original. De janeiro/2027 em diante, `dias[].desconto` é negativo quando a diferença soma.
- `unidades[]` traz também `servico` (o do Faturamento; nulo se não foi informado), `lancado` (a soma dos dias como foram lançados), `diferenca` (com sinal) e `motivo` (`20270215`). `lancaveis[].unidades[]` traz `servico`, `diferenca` e `motivo` de cada mês aberto, para a janela de lançar. Tudo nulo para quem não vê valores.

### Etapa 8: ligar a página
Trocar os dados de exemplo pelas funções, uma aba por vez, na ordem da tabela acima. Manter o layout aprovado. Tirar a faixa "Rascunho" só quando a última aba estiver ligada.

### Etapa 9: aba Evolução ✔ criada em 31/12/2026 (`20270211_folha_evolucao.sql`)
A folha de cada pessoa, mês a mês, tirada dos Extratos Mensais. É um histórico: organiza o que a folha trouxe, sem regra de cálculo. Os extratos e as liberações entram direto no banco, nunca em arquivo.
- **`folha_extrato_arquivos`**: uma linha por folha importada. `competencia`, `folha` (`Mensal`, `Adiantamento`, `13º 1ª parcela`, `13º 2ª parcela`), `arquivo`, `emissao`, os totais impressos e `pessoas`. PK própria e uma só por `competencia + folha`. É ela que vai para o registro geral: qual folha, quando e quantas pessoas. As linhas dos extratos não são copiadas para lá.
- **`folha_extrato_pessoas`**: uma linha por pessoa em cada folha, com o cabeçalho e os totais do extrato. **Não há chave única:** quem muda de filial no mês tem duas linhas, e a leitura soma todas. `unidade` sai sozinha do número da `filial`: quem carrega não preenche. As filiais 1 e 2 são o Itaim (`20270221`): a 2 era outro CNPJ no mesmo endereço, até julho/2021. `folha_evolucao` vê transferência pelo nome da unidade, não pelo número.
- **`folha_extrato_verbas`**: as verbas de cada linha de pessoa, na `ordem` do extrato. `valor` é sempre positivo; o sinal vem do `tipo` (`Provento`, `Desconto`, `Informativa`).
- **`folha_verbas`**: o que cada verba faz na aba. `codigo`, `tipo`, `folha` (vazia = todas), `nome`, `grupo`, `ordem` e `ferias` (marca o mês como de férias). Mudar aqui muda a aba, sem mexer na função. Verbas com o mesmo nome viram uma linha só. Verba sem cadastro entra no grupo do tipo dela, com o nome da folha.
  - Grupos: `bruto`; `descontos`; `já pago` (adiantamento do mês e de férias: sai dos descontos e, assim, soma no líquido); `rescisão` (`20270224`: o que foi pago na rescisão. A folha lança como desconto, porque é pago por fora: sai dos descontos e soma no líquido, como o `já pago`); `abate 13º` (a 1ª parcela descontada na 2ª: diminui o 13º no bruto, e o líquido não muda); `fora` (não aparece; é o único que aceita informativa).
- **`folha_evolucao_leitores`**: quem pode ler, por matrícula. **Sem atalho de administrador** (pedido do usuário, 31/12/2026): `pode_ver_valores` não serve aqui, porque qualquer administrador libera qualquer pessoa nele.
- **`folha_evolucao_matriculas`** (`20270225`): o que a Evolução precisa saber de uma matrícula e que não está na folha nem no cadastro. `anterior` é a matrícula anterior da mesma pessoa (única: quem voltou duas vezes tem duas ligações), `troca` diz que só mudou o número, sem saída, e `saida` é a data conferida (`AAAA-MM-DD`, ou `AAAA-MM` quando só se sabe o mês) de quem não está no cadastro. As folhas não mudam: cada valor continua na matrícula de origem. Os dados entram direto no banco, depois de conferidos: as primeiras saídas e ligações entraram em 01/01/2027.
- **`folha_pj_notas`** (`20270226`): o que quem é PJ recebeu em cada mês. A folha importada não tem esses meses, e por isso eles ficam em uma tabela só deles. Uma linha para o contrato (`item` `contrato`, uma só por pessoa e mês) e uma para cada nota de variável (`item` `variável`). `valor` é o bruto, `irrf` é o imposto retido na fonte, e o líquido é a diferença. `nota` vazia quer dizer que o valor é o do contrato e ainda não foi conferido com a nota fiscal: ao conferir, a linha é corrigida, não apagada. `matricula` é a do cadastro, a de hoje.
- **`tata_plus.folha_evolucao(p_matricula default null)`**, só leitura. Sem matrícula: as duas listas, `pessoas` (os ativos) e `desligados`. Com matrícula, de qualquer uma delas: as colunas (meses e anos), as linhas com valores, variações e cores, e as movimentações, tudo pronto. Quem não está liberado recebe `ve_valores` falso e a lista vazia.
  - `desligados` (`20270222`): quem tem folha e não está ativo. Os do cadastro vêm com os dados dele e a data em `desligamento`. Quem não está no cadastro vem da última folha, como está nela, com `desligamento` só se o dia foi conferido e está em `folha_evolucao_matriculas`. `ultima_folha` é o mês da última folha. Cada matrícula é uma linha, a não ser as ligadas em `folha_evolucao_matriculas`, e `nome_repetido` avisa quando o mesmo nome está em outra matrícula. A lista sai das folhas gravadas: uma carga nova aparece sozinha.
  - `Média mensal` (`20270223`): verba dentro da linha `liquido`, só nas colunas dos anos. É o líquido do ano que a tela mostra, dividido pelos meses em que a pessoa tem folha. Mês sem folha não conta no divisor, e o 13º não é um mês a mais. `variacoes` e `cores` comparam com a média do ano anterior, e `dicas` traz o texto pronto de cada ano.
  - `rescisao` (`20270224`): campo da coluna do mês, só em quem saiu. `tipo` é `saida` (o primeiro mês em que a folha traz a pessoa como `Demitido` ou a verba da rescisão) ou `complementar` (os seguintes), e `valor` é o que a rescisão pagou naquele mês: 0 quando os descontos passaram do que havia a receber. O mês vem da folha, não do cadastro.
  - **Quem saiu e voltou** (`20270225`): uma linha do tempo só, pela matrícula mais nova, com todos os períodos. A regra está em `evolucao_periodos`, usada pela lista e pelo detalhe. Nas listas, `periodos` traz `matricula`, `admissao` e `saida` de cada um, só para quem tem mais de um; a saída vem do cadastro ou de `folha_evolucao_matriculas` e, sem elas, só o mês (`AAAA-MM`), da folha. No detalhe, o tempo fora é uma coluna `tipo` `fora`, sem valor, nos meses e nos anos: não é zero nem entra na média.
  - Cada período começa do zero: o mês da volta não tem variação nem cor, e cargo, salário, unidade e pontos não se comparam com o período anterior. Nas movimentações: `Saída`, `Recontratação` e `Efetivação` (estagiário ou aprendiz que virou CLT no mesmo mês ou no seguinte; o fim desse contrato é `rescisao.tipo` `efetivacao`, não saída). Mês com duas matrículas soma as duas. Troca só de número, sem saída, junta sem criar período. `Demitido` na folha de quem continuou trabalhando é transferência de CNPJ: não é saída nem ganha marca.
  - **Quem virou PJ** não saiu da empresa: contrato `PJ` em Direitos e folha encerrada. A movimentação é `Mudança para PJ`, no mês em que a folha acabou, e `rescisao.tipo` é `pj`: o valor continua, sem ser desligamento. Sócio com a folha em dia não muda.
  - **Os meses de PJ** (`20270226`) vêm de `folha_pj_notas` e entram na mesma linha do tempo: `Contrato PJ` e `Variável PJ` no Bruto, e o imposto em Descontos, na linha `IRRF` da folha. No mês da mudança, a folha CLT e a nota somam. O FGTS fica vazio, e cargo, salário e unidade continuam os de antes. Quem nunca teve folha aparece só com esses meses. Mês de PJ conta na média mensal.
  - Mês só com adiantamento é "sem folha". O ano compara só os meses que existem nos dois. As mudanças de filial de maio/2025 (3 e 5 para 1) não são transferência.
  - Conferência de cada mês: o líquido da tela = soma dos líquidos impressos de todas as folhas do mês + o que está em `já pago` e em `rescisão` + as notas de PJ (`valor - irrf`).
- **O que outras abas podem ler daqui em vez de guardar de novo** (só apontado: nada mudou nelas): o feriado e o FGTS que a folha pagou, o salário e as horas de cada mês e o custo total por mês e unidade. Gorjeta e prêmio continuam vindo das planilhas: a folha serve para conferir. Ler daqui em outra aba mostra os números a quem abre aquela aba.

## 4. Regras de cálculo

**As regras serão reescritas pelo usuário.** Estas são as da página hoje. As marcadas com ✔ já foram confirmadas.

- **Gorjeta do dia** = valor × (1 − retenção) ÷ pontos de quem estava presente, na unidade daquele dia. O repique é dividido pelos pontos do mês. A sobra de centavos vai para a última pessoa da unidade.
- ✔ **Prêmio** = (pontos × valor do ponto − metas não cumpridas + bônus) × dias na unidade ÷ dias do período + acréscimo. A parte antes do acréscimo nunca é negativa e vira zero para quem perde tudo; o acréscimo entra sempre inteiro.
- ✔ Dias de afastamento pelo INSS, de suspensão de contrato e de licença-maternidade não contam para o prêmio, igual à gorjeta (29/12/2026).
- ✔ Demissão no período zera o prêmio.
- ✔ Troca de unidade no meio do período divide os valores pelos dias em cada uma.
- ✔ Os pontos não mudam no meio do mês.
- ✔ Faltas e atestados contam no mês inteiro, mesmo com troca de unidade. Atestados somam o período anterior, lido sempre no absenteísmo, e o atual.
- ✔ **Salário da pessoa** = salário do cargo; com contrato de 150 horas, × 150 ÷ 210, menos estagiário e aprendiz (30/12/2026).
- ✔ **Banco de horas** = salário da pessoa ÷ horas mensais do contrato × 1,5 × horas a pagar (30/12/2026).
- ✔ **Feriado** = salário da pessoa ÷ horas mensais do contrato × 2 × horas em centésimos (31/12/2026). Não entra no total recebido.
- **BCH** = banco de horas + bonificação. **Total recebido** = gorjeta + prêmio + BCH.
- ✔ FGTS 8% e INSS 26,8% só sobre gorjeta e banco de horas. Prêmio e bonificação não têm.
- **Média por ponto** = total da unidade ÷ soma dos pontos de prêmio do mês.
- **12 meses** = total do mês ÷ média mensal dos 12 anteriores, sem os meses em que a pessoa não estava.
- **Total a pagar** = fixo proporcional + gorjeta + prêmio + extras − descontos − adiantamentos, antes de INSS e IRRF da pessoa.

## 5. Conferência de cada etapa

1. Testar em transação desfeita (`begin … rollback`), com dados inventados.
2. Sem login e sem acesso à página: a função recusa.
3. Com a página e sem o botão: lê, mas não grava. Sem a área `folha`: os valores vêm `null`.
4. Mês fechado: toda gravação é recusada.
5. Soma das pessoas = total da unidade; gorjeta distribuída = gorjeta arrecadada líquida.
6. Depois da importação: o total de cada mês e unidade bate com a planilha, ao centavo.
7. Demissão, admissão e troca de unidade no meio do período: total dos meses fechados continua igual.

## 6. Decisões pendentes

| Decisão | Trava a etapa |
|---|---|
| Em que meses saem as parcelas que faltam da provisão de novembro/2026: 2 no Itaim e 4 em Pinheiros? Em 01/01/2027, o usuário ainda ia decidir: nada cadastrado em janeiro. | 7 |
| Onde lançar a gorjeta paga na rescisão, para redistribuir a diferença entre os ativos? | 5 |
| Os meses de PJ entram pelo valor do contrato, com 6% de IRRF. O usuário passa as notas a partir de 04/01/2027: o valor proporcional do mês da mudança, as variáveis e o imposto de cada nota. Até lá, `nota` fica vazia em `folha_pj_notas`. | — |
| Quem está no INSS ou em licença-maternidade fica com o fixo cheio, só pelos dias na empresa? Hoje fica. | — |

**Resolvidas em 29/12/2026:** metas sem regra e divergências da regra são preenchidas pelo usuário na página; suspensão de contrato conta como afastamento; quem vê os valores é liberado no app, na área `folha`.

**Resolvidas em 30/12/2026:** o banco de horas não entra sozinho pelas baixas do RHID: as horas a pagar são digitadas; o valor da hora é dividido pelas horas mensais do contrato de cada pessoa, e não por 220; essas horas ficam no cadastro da aba Direitos; quem tem contrato de 150 horas recebe o salário proporcional; quem é PJ fica fora do Fechamento, dos KPIs e dos Lançamentos.

**Resolvidas em 31/12/2026:** o feriado trabalhado vem sozinho da página Feriados, com a hora do contrato em Direitos, em dobro, e não por 220; feriado sem decisão não segura o fechamento, e o que for decidido depois entra no mês seguinte; estagiário não recebe feriado.
