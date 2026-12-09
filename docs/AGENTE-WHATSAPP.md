# Agente RH no WhatsApp (Sam)

O Sam fica num **grupo de WhatsApp** e responde perguntas sobre a base do RH quando é chamado.
Ex.: "Sam, quantas entrevistas a Jéssica agendou?", "@Sam quem folga sábado no Itaim?".

Decisões do usuário (28/10):
- **Grupo** (todos do grupo perguntam) e, desde 02/11, **privado só para números cadastrados** (Victor, Tito, Binho e Cinthia).
- **Todos do grupo podem perguntar**: o controle é o grupo, e grupo novo nasce pendente.
- **Responde só quando chamado**: "Sam, …", @Sam ou reply a uma mensagem dele.
- **Pergunta em várias mensagens** (12/11): o Sam espera `agente_config.atraso_resposta_s` (padrão 8 s) antes de
  responder; se chegar outra mensagem da mesma conversa nesse tempo, responde uma vez só, juntando tudo ("Oi Sam" /
  "posso perguntar?", ou uma palavra corrigida, que o WhatsApp manda como mensagem nova). `'0'` desliga.
- **Instância uazapi do Sam** (`sam`, número 5511939311173). Ela só enviava (resumos, aniversários, pendências)
  e não tinha webhook. O agente tem **fluxo próprio no n8n** (porteiro). Os fluxos existentes não foram mexidos.
- **IA via OpenRouter**, reaproveitando a `LLM_API_KEY`: **Claude Sonnet 5.5** no WhatsApp, na reunião e na ata. O modelo
  do WhatsApp fica em `agente_config.modelo_whatsapp` (vale em 1 min, sem publicar; vazio = Sonnet). De 11 a 12/11 o
  WhatsApp rodou no GPT-6 Luna (~US$ 0,004 por resposta, contra ~US$ 0,05 do Sonnet) e voltou para o Sonnet: com as
  mesmas regras, o Luna errou estimativas (folga provável pelo histórico) e trocou nomes de quem perguntou.
- **Consulta livre só-leitura**, sem colunas sensíveis.

> ⚠️ Adicionar alguém ao grupo = dar acesso aos dados que o Sam consulta (a resposta é vista por todos do grupo).

## Status (checklist vivo)

- [x] Banco: grupos autorizados, histórico/auditoria, log de ignorados (7 dias), senhas, estilo do prompt,
      papel `agente_leitor` + schema `agente` e o executor de consultas só-leitura.
- [x] Teste de segurança (28/10): 13 tentativas bloqueadas (tabela fora de `agente`, coluna sensível,
      função do portal via `public.`, `current_setting`, `query_to_xml`, `pg_proc`, `pg_sleep`, `;`);
      o papel não lê `dp_rh` direto e não grava nem chamando função que grava (read-only).
- [x] Edge `agente-whatsapp` v3 (modo grupo). Testes 28/10: pergunta em grupo novo → fica pendente;
      conversa normal → ignorada (nada gravado); modo teste → "Jéssica, são *9 exames* vencidos ou vencendo…".
      Entrevistas da Jéssica → 80 candidatos / 86 entrevistas (bate com a consulta manual). Modelo: `anthropic/claude-sonnet-5.5`.
- [x] Senha própria para o modo teste (a do webhook fica visível no n8n/uazapi e não abre o modo teste).
- [x] Token da instância `sam` validado na uazapi (conectada) e gravado no banco (`agente_config.uazapi_token`, fora do repo).
- [x] Grupo **Agentes** (`120363406109168905@g.us`, 3 participantes, o Sam já está dentro) liberado em `agente_grupos`.
      `bot_ids` = número + LID do Sam (`5511939311173,83499130314972`) — o grupo usa LID.
- [x] Fluxo próprio no n8n criado: **Agente RH — Sam (WhatsApp)** (`w45flILm6pftpj1V`, projeto pessoal Victor Carvalho),
      https://auto.tatasushi.tech/workflow/w45flILm6pftpj1V — **ainda desligado**.
- [x] **Ligado (28/10, ok do usuário)**: fluxo publicado no n8n; webhook da instância `sam` →
      `https://auto.tatasushi.tech/webhook/agente-rh-sam` (enabled, evento messages, excluir wasSentByApi).
      Teste de conexão (mensagem falsa de privado) → execução n8n com sucesso, parou no "não é grupo".
- [x] Primeiras perguntas reais no grupo Agentes (28/10, 23h56): "Sam," e **@Sam** reconhecidos (o grupo usa LID),
      resposta citando a pergunta, id da resposta gravado (reply ao Sam funciona). Sem erros.
- [x] **Mapa ampliado** a partir de `docs/mapas/dp_rh.md` + **nível por grupo** (28/10): básico = 38 visões
      (`agente`), completo = +14 restritas (`agente_restrito`: atas, avaliações, valores, reclamações). Grupo Agentes = completo.
      Teste: "últimas pautas da reunião de RH" → completo resumiu a reunião de 21/10; básico respondeu que não tem acesso.
- [x] **Grupo oficial (28/10)**: **DP/RH TATÁ SUSHI** (`120363040657807495@g.us`, 8 participantes) liberado, nível completo.
      **Agentes** continua ativo como grupo de teste (completo).
- [x] **Privado (02/11)**: Victor (5511934252017, matrícula 7) e Tito (5511976149080, matrícula 8, CEO) cadastrados
      em `dp_rh.agente_usuarios`, nível completo, com o LID de cada um. Edge v6 responde no privado só a cadastrados
      (sem precisar chamar "Sam"); fluxo n8n passa a repassar tudo que chega (descarta só o que o Sam enviou).
- [x] **Fotos (02/11)**: `agente.colaboradores.foto_url` (avatar do app). Edge v7 transforma linhas "Nome: <link do avatar>"
      da resposta em imagem no WhatsApp (uazapi `/send/media`, até 10); se a imagem falhar, manda o link como texto.
      Envio real confirmado em 02/11 (resposta do aviso #28 ao Tito, 1 foto, sem erro).
- [x] **Avisos de pergunta sem resposta (02/11)**: vão para o privado do responsável (`agente_config.responsavel_telefone`
      = Victor) com quem perguntou (nome pelo cadastro de colaboradores), onde, a pergunta, o motivo e o que o Sam respondeu.
      Casos: número não cadastrado, grupo não liberado, a IA chamou `sem_resposta` (dado inexistente / fora do alcance /
      depende de uma pessoa), erro. Limite 10 avisos/h por origem. O aviso entra no histórico do Victor (o Sam lembra dele).
- [x] **Comandos do responsável (02/11)**: cada aviso tem número (#id). No privado com o Sam o Victor escreve
      `responde 27` (a IA responde a pergunta original para a pessoa/grupo), `libera 27` (cadastra o número ou libera o grupo,
      nível básico, e responde), `27: texto` (manda o texto dele pelo Sam) ou `ignora 27`. Sem número = último aviso aberto
      (24h). O Sam confirma cada comando. Aviso manual: `?teste=<senha>&aviso=1` (usado p/ a pergunta do Tito de 01/11, #28).
      Se a pergunta veio de quem não estava liberado, a resposta começa explicando: "Seu número ainda não estava liberado…
      Reportei para o Victor e ele já liberou o acesso. Agora, sobre a sua pergunta:" (ou "…mas o Victor pediu para eu
      responder" quando continua sem cadastro).
- [x] **Identidade (02/11)**: nas instruções fixas (código): o Sam é o assistente virtual do RH, não uma pessoa, e se reporta
      ao responsável (`responsavel_nome`, Victor) — o que não resolver, alinha com ele. Não anuncia; só diz se perguntarem.
- [x] **Cinthia liberada (10/11)**: Cinthia Santana Moreno (sócia executiva, matrícula 1), privado, nível completo
      (número do cadastro do app).
- [x] **Binho liberado (04/11)**: Fabio Yuzo Shiguematsu (Binho, sócio-chef executivo, matrícula 2, 5511999400971),
      privado, nível completo. Ele tinha escrito ao Sam antes de ser liberado (avisos #38 "Boa tarde" e #40 "término da
      experiência do Diogo"); o #40 foi respondido com `libera 40` (16:02) e desde então ele conversa direto com o Sam
      (sanções, banco de horas, foto de colaborador). Edge v13: no `responde N` o Sam olha o cadastro **atual** — quem foi liberado depois da pergunta
      recebe "Seu número ainda não estava liberado… Reportei para o Victor e ele já liberou o acesso" e a resposta sai no nível
      de hoje; a confirmação do `libera N` mostra o nível real (`agente_liberar` devolve o nível e mantém o que já existia).
- [x] **Sam na reunião (07/11)**: página `compliance/kpis/rh/sam.html` (Governança › RH › Sam — Reunião). Ouve a reunião
      presencial pelo microfone, responde por voz quando chamam "Sam, …" (ou pelo botão) e, ao encerrar, faz a ata (junto das
      atas de RH), manda o resumo no grupo DP/RH TATÁ SUSHI, a ata completa ao responsável e fala o fechamento na sala.
      Áudio pelo OpenRouter, mesma chave do Sam. Testes: voz → transcrição de volta idêntica (0,7 s); áudio gravado pelo
      navegador (webm/opus) transcrito igual; pergunta falada → "dezessete vagas… seis de sushiman"; ata de exemplo com
      resumo do grupo e fechamento; página no navegador com microfone simulado (sem erros). Ver seção *Reunião*.
- [x] **Conhecimento do Portal Líderes (07/11)**: o Sam lê o portal e age pelos valores do TATÁ — ver seção
      *Conhecimento*. Base `dp_rh.agente_conhecimento` (57 páginas → 220 trechos, 26 arquivos, Código de Ética e
      Uniformes/EPIs transcritos → 56 trechos), edge `agente-portal` (leitura diária 05h41 + "atualiza portal"),
      ferramenta `buscar_portal`, identidade + "o que o responsável ensinou" sempre nas instruções, comandos
      `aprende:` / `esquece N` / `atualiza portal`, logos do portal enviados como imagem. Testes (modo teste, Sam v14):
      plano de saúde (6 meses, CLT, desconto em folha + link), missão, EPIs do sushibar, celular no expediente (Código de
      Ética), logo do Poke (3 imagens), fim da experiência do Diogo (30/11, sem "45+45 de mercado").
- [x] **Cardápio do TATÁ House (04/11)**: o Binho perguntou "o que tem no almoço dos funcionários hoje" (aviso #83) e o Sam
      não achou — o cardápio fica em `tata_refeicoes`, fora do mapa. Novas visões (§13): `agente.cardapio_dia`,
      `cardapio_itens`, `cardapio_cozinhas`, `cardapio_avaliacoes`, `restricoes_alimentares`; completo:
      `agente_restrito.colaborador_restricoes`. Custo/quantidade/insumos ficaram de fora (vazios no banco).
- [x] **Estilo sucinto (02/11)**: entrou no código (instruções fixas, com prioridade sobre `prompt_estilo` do banco) — o
      `UPDATE` no banco pedia aprovação do Supabase que não chegava no celular. Responde em 1–3 linhas; só aprofunda quando pedem.
- [ ] **Prompt**: usuário vai passar o jeito de responder + mapa de tabelas → reescrever `prompt_estilo` (e visões, se faltar algo).
- [ ] Na 1ª mensagem real, conferir o payload em `agente_webhook_log` (formato da uazapi não confirmado na doc):
      @menção pelo contato (se o Sam usar ID anônimo/LID, cadastrar em `bot_ids`) e reply.
- [ ] Limpeza (precisa de ok p/ apagar): conversas de teste em `agente_mensagens`; grupo de teste
      `000000000000000000-teste@g.us` (inativo); sem uso: `tata_plus.agente_sql`, `tata_plus.agente_catalogo`,
      `tata_plus.agente_segredo()` (sem parâmetro).

## Fluxo

```
Pessoa no grupo Agentes: "Sam, quantas entrevistas a Jéssica agendou?"
        │
        ▼
uazapi (instância sam) ── webhook ──► n8n: "Agente RH — Sam (WhatsApp)"  (fluxo próprio)
                                        [Recebe WhatsApp]  POST /webhook/agente-rh-sam
                                              │
                                        [É mensagem de grupo?] ──não──► para (privado)
                                              │sim
                                        [Envia para o cérebro]  POST …/agente-whatsapp?k=<senha>
                                              │
                                              ▼
Supabase · Edge agente-whatsapp (o "cérebro")
  1. É grupo autorizado?          dp_rh.agente_grupos (novo → pendente, não responde)
  2. Chamaram o Sam?              "Sam, …" · @Sam · reply a mensagem dele (senão ignora, nada gravado)
  3. Histórico do grupo (3h)      dp_rh.agente_mensagens
  4. Claude (OpenRouter) ⇄ consultar_banco → tata_plus.agente_consultar (só-leitura; `agente` + `agente_restrito` se completo)
  5. Responde no grupo citando a pergunta  → uazapi /send/text (token da instância sam)
  6. Grava pergunta, quem perguntou, SQL rodado, modelo, tokens
```

O n8n só repassa; quem decide (grupo autorizado, chamado ou não) é o cérebro. O nó que chama o Supabase
tem `continuar em erro`, e a senha do webhook vai na URL dele.

## Prompt

Duas partes, montadas a cada pergunta:
- **Estilo** (persona, tom, formato da resposta): `dp_rh.agente_config`, chave `prompt_estilo`.
  Editar no banco vale em até 1 minuto, **sem publicar código**.
- **Técnico** (como consultar, o que não pode, data/hora, mapa das visões): fixo no código da edge.
  O mapa é lido do banco: o comentário de cada visão/coluna em `agente` vira explicação para a IA.

```sql
update dp_rh.agente_config set valor = $p$…novo estilo…$p$, atualizado_em = now() where chave = 'prompt_estilo';
```

## O que o agente enxerga

Fonte: `docs/mapas/dp_rh.md` (mapa do schema, com as regras de leitura). Cada grupo tem um **nível**:

- **básico** (padrão de grupo novo) — schema `agente`, 43 visões: colaboradores, recrutamento (candidaturas, entrevistas,
  testes, vagas, agenda dos líderes), escalas (dias, padrão, horários, controle), ausências, férias, banco de horas,
  feriados, exames, HC programado, cargos, admissões + documentos da admissão, pastinha de documentos + catálogo +
  exceções, demissões, sanções, solicitações, armários + histórico, estoque (sem custo), limpeza (sem fotos), agenda,
  score de líderes, líderes responsáveis, reconhecimentos, treinamentos, premiações (sem valor), chamados de manutenção,
  **cardápio do TATÁ House** (cardápio do dia por cozinha, itens, cozinha de cada unidade, avaliações anônimas, catálogo de
  restrições — schema `tata_refeicoes`, desde 04/11).
- **completo** — + schema `agente_restrito`, 16 visões: atas das reuniões de DP/RH, avaliações (experiência, desempenho,
  liderança — só o consolidado) + legado, salários por cargo, pontos da loja, banco de horas com custo, diárias de teste
  e pretensão, salário das vagas, valores de rescisão, VT, custo de estoque, custo de manutenção, premiações com valor,
  reclamações trabalhistas, restrições alimentares de cada colaborador, **recibos de férias com valor líquido pago**
  (`ferias_recibos`, desde jan/2023, 07/11).
- **Contatos (09/11)**: celular e e-mail de colaborador **só na conversa privada de nível completo** (decisão do
  responsável), pela ferramenta `contato_colaborador` (`tata_plus.agente_contato`: cadastro do app, até 5 pessoas por
  nome, mín. 3 letras). Fica fora das visões — a consulta livre ao banco não alcança — e a ferramenta não existe em grupo
  (nem no DP/RH) nem na reunião.
- **Fora em qualquer nível**: ouvidoria, respostas de clima e de desligamento, CPF, ficha da admissão (e telefone/e-mail
  fora do privado completo).

```sql
update dp_rh.agente_grupos set nivel = 'completo' where chat_id = '…@g.us';   -- ou 'basico'
```

Para liberar mais: criar a visão em `agente` (básico) ou `agente_restrito` (completo) + `grant select` ao papel +
**comentário** na visão/colunas (vira explicação para a IA; o mapa é relido a cada 10 min, sem publicar).
Consultas passam por `tata_plus.agente_consultar` (filtro de texto + SET ROLE `agente_leitor`/`agente_leitor_total` +
transação read-only + timeout 8s + 200 linhas).

Arquivos: `supabase/migrations/20261028_agente_whatsapp.sql`, `supabase/functions/agente-whatsapp/index.ts`.

## Conhecimento (Portal Líderes) — 07/11

O banco diz **o que aconteceu** (números, datas, pessoas); o portal diz **como o TATÁ funciona** (regras, benefícios,
processos, conduta, identidade). O Sam usa os dois:

| Camada | Onde fica | Como o Sam usa |
|---|---|---|
| Dados | visões `agente`/`agente_restrito` | `consultar_banco` |
| Conteúdo escrito do portal | `dp_rh.agente_conhecimento` (fonte `portal`) | `buscar_portal` (busca por palavras, 6 trechos) |
| Documentos (PDF em imagem/tabela) | `docs/conhecimento/*.md` → fonte `pdf` | `buscar_portal` |
| Arquivos (PDF, DOCX, logos) | fonte `arquivo` (nome + link) | manda o link; imagem do portal vira imagem no WhatsApp |
| Identidade (conceito, missão, visão, valores) | página `idconceitual` (`conhecimento_sempre_paginas`) | **sempre** nas instruções |
| Ensinado pelo responsável | fonte `victor` (`aprende: …`) | **sempre** nas instruções, vale mais que o portal |

- **Leitura do portal**: edge `agente-portal` lista páginas/arquivos pela API pública do GitHub (`main`, a mesma que o
  menu usa), baixa o publicado em `lideres.tatasushi.tech`, extrai o texto escrito (aba **Sobre** dos dashboards; corpo
  das páginas institucionais/conceitos) e grava por seção. Roda todo dia às **05h41** (pg_cron `agente-portal-diario`)
  e quando o responsável manda **`atualiza portal`**. Nada é apagado: trecho que sumiu fica inativo.
- **Documentos**: PDF que é imagem ou tabela (Código de Ética, livrete de EPIs) é transcrito para
  `docs/conhecimento/<nome>.md` (`# título`, `> Link: <pdf>`, uma seção por `## `). Depois do merge no `main`, a leitura
  diária pega sozinha. A apólice do seguro ficou só como link (dois subgrupos de capital, não dá para afirmar o valor de
  ninguém). A apresentação (`APRES TATA SUSHI.pdf`, 47 páginas em imagem) ainda não foi transcrita.
- **Valores na prática** (instruções fixas, `COMO AGIR`): Ética = não chuta, diz que não achou e avisa; Respeito = não
  expõe colegas; Excelência = confere o número, prefere a fonte oficial; Harmonia = tom cordial, conflito → liderança/RH;
  Não desperdício = curto. E: nunca usar "padrão de mercado"/CLT genérica no lugar da regra do TATÁ.
- **Ensinar pelo WhatsApp** (privado do responsável com o Sam):
  - `aprende: o período de experiência é 14 + 46 dias (60 no total)` → grava e responde com o número (#id);
  - `esquece 12` → desativa o que foi ensinado;
  - `atualiza portal` → relê o portal agora e responde com o resumo.
- **Configuração** (`dp_rh.agente_config`): `portal_secret` (senha da edge), `conhecimento_sempre_paginas` (páginas que
  vão sempre nas instruções), `conhecimento_paginas_completo` (páginas só para nível completo: folha, reclamações,
  cargos e salários), `portal_sincronizado_em` / `portal_sincronizado_resumo` (última leitura).
- **Conferir**: `select tata_plus.agente_conhecimento_buscar('plano de saúde', true, 6);` ·
  `select tata_plus.agente_conhecimento_sempre(true);` · `select tata_plus.agente_conhecimento_catalogo(true);`

## Reunião presencial (Sam ao vivo) — 07/11

```
Página sam.html (celular/notebook na mesa, dentro do app Plus)
  "Testar o microfone" (5 s) → teste_mic → mostra o que o Sam entendeu
  microfone "cru" (sem filtro de chamada) → trechos cortados nas pausas (só vai o que tem ≥ 0,3 s de voz;
  o que o microfone pega enquanto o Sam fala é descartado)
  → edge agente-reuniao (token do portal + acesso à página governanca-kpis-rh-sam)
      trecho   → transcrição OpenRouter (openai/gpt-transcribe; se vier vazia, whisper-large-v3-turbo)
               → dp_rh.agente_reuniao_falas · registro de cada trecho em dp_rh.agente_reuniao_trechos
               → "Sam, …"? → perguntar
      perguntar→ edge agente-whatsapp ?reuniao= (mesmo cérebro: banco + portal + ensinado; contexto dos últimos 10 min)
               → resposta curta para falar → voz OpenRouter (microsoft/mai-voice-2.1-flash, pt-BR-Rafael)
      encerrar → Claude escreve ATA (padrão "Síntese executiva da reunião" das atas de RH, sem ícone nem
                 assinatura) + RESUMO + FECHAMENTO FALADO
               → dp_rh.alinhamento_transcricao (id_externo sam-<id>): conteudo = ata, resumo, transcricao,
                 origem = 'sam' · só o RESUMO vai para o WhatsApp (grupo DP/RH; nos testes, o responsável)
               → cada pendência vira card em "Pendentes" no quadro "Binho, Cinthia e Victor"
                 (etiqueta do quadro + responsável quando ficou claro na reunião + prazo, se dito)
      fala_final → o Sam fala o fechamento na sala
  pg_cron agente-reuniao-varrer (10 min): reunião sem fala há `agente_config.reuniao_varredura_min` minutos (padrão 120;
  era 20 até 23/11, quando a tela bloqueou e o resumo foi para o grupo no meio da reunião) é encerrada e ganha ata
```

- **Uso**: abrir a página, aparelho no meio da mesa, carregando; "Começar reunião" (só um apito curto avisa que está
  gravando — desde 11/11 o Sam não fala sozinho); perguntar com "Sam, …" ou o botão; "Encerrar e gerar ata".
- **Tela ligada** (23/11): com a tela apagada o celular congela a página e o Sam para de ouvir. A página pede ao celular para
  não apagar a tela (Wake Lock; o app Tatá Plus libera `screen-wake-lock` no iframe desde 23/11) e, se não der, toca um
  vídeo mudo de 2 s em loop. Indicador: "🔒 A tela vai ficar ligada" (verde) ou aviso vermelho. Ao voltar para a página,
  pede de novo; ao encerrar, solta. Bloquear na mão ou trocar de app ainda para a gravação.
- **Acesso**: admins veem a página; os demais, liberados em Auditoria de páginas. Só quem abriu a reunião mexe nela.
- **Configuração** (`dp_rh.agente_config`): `reuniao_modelo_transcricao`, `reuniao_modelo_voz`, `reuniao_voz` (outras vozes
  pt-BR: Pedro, Caio, Luana, Harper — `pt-BR-<Nome>:MAI-Voice-2.1-Flash`), `reuniao_grupo_resumo` (chat do grupo).
  **Em teste (desde 07/11):** `reuniao_grupo_resumo` aponta para o telefone do responsável, então o resumo vai para o
  privado dele e não para o grupo. O grupo DP/RH está guardado em `reuniao_grupo_resumo_oficial`; para valer, copiar
  esse valor de volta para `reuniao_grupo_resumo`.
- **Custo** (estimativa, 2 h): transcrição ~US$ 0,54 + respostas ~US$ 0,30–0,60 + voz centavos + ata ~US$ 0,15 ≈ R$ 6–8.
- **Tabelas**: `dp_rh.agente_reunioes` (status, ata, resumos) e `dp_rh.agente_reuniao_falas` (transcrição bruta, sensível).
- **Kanban**: `agente_config.reuniao_quadro` (quadro) e `reuniao_responsaveis` (nome/apelido → matrícula, ex.:
  `{"Binho":"2","Fabio":"2","Cinthia":"1","Victor":"7"}`; só membros do quadro). A IA escolhe a etiqueta entre as do
  quadro ("Outros" se nenhuma servir) e só põe responsável se a reunião disse quem faz — para o card sair pronto,
  diga o nome na hora ("Cinthia, você divulga a vaga até sexta?"). Prazo dito vira a data do card. Uma vez por
  reunião (`dp_rh.agente_reuniao_cards` liga reunião → cards); o resumo do WhatsApp diz quantas demandas foram criadas.
- **Quem falou o quê** (`supabase/functions/agente-reuniao/vozes.ts`): além dos trechos, a página grava a reunião
  inteira em μ-law 8 kHz (~29 MB/hora, AudioWorklet) e manda 1 pedaço por minuto (`acao: gravacao` → storage privado
  `agente-reuniao` + `dp_rh.agente_reuniao_audio`). No fim, o áudio é separado por vozes no OpenRouter
  (`elevenlabs/scribe-v2` com `diarize`; o `deepgram/nova-3` de lá não separa) em blocos de até 10 min, e antes de cada
  bloco vão os trechos das vozes cadastradas (`dp_rh.agente_vozes`, até 12 s por pessoa): a voz da reunião que cai junto
  com o trecho do Victor é o Victor. A transcrição vira "[HH:MM] Nome: …" ("Pessoa A" = voz não cadastrada; "Sam" pelos
  intervalos em que ele falou) e é a que a ata usa (fica em `alinhamento_transcricao.transcricao`). Se a separação
  falhar ou não houver gravação, a ata usa a transcrição ao vivo. A gravação é apagada depois da ata (as que sobrarem,
  em 3 dias, pela varredura).
  - **Em etapas** (18/11): a edge tem ~2 s de CPU por chamada, e uma reunião de 1h25 estourou ao separar tudo de uma
    vez. Cada chamada cadastra as vozes da rodada ou separa até 2 blocos e grava em `dp_rh.agente_reuniao_blocos`; a
    seguinte é chamada pela própria edge (`?k=` `continuar_ata`), e a última faz a ata. Reunião parada em
    "gerando_ata": `?k=` `{"acao":"refazer_ata","reuniao":"<id>","forcar":true}` continua de onde parou.
  - **Um bloco por vez** (09/12): com 2 blocos ao mesmo tempo, o OpenRouter recusou um deles com 402 ("would exceed
    your available credits given your current in-flight requests") mesmo com US$ 39 de saldo — ele reserva crédito para
    cada pedido em andamento —, e a ata, que começou com o outro bloco ainda em andamento, também levou 402. Agora a
    separação vai um bloco por etapa e, se vier esse 402, espera 20 s e tenta de novo (até 2 vezes; vale também na ata).
  - **Cadastro**: rodada de nomes — pelo comando de voz **"Sam, se apresente"** (ele conta o que faz e pede a rodada; a
    página abre a rodada logo depois da fala, por até 3 min ou até "Terminar rodada") e pelo botão "Rodada de nomes"
    (alguém novo). É uma vez só por pessoa: a fala deixa claro que depois disso ele reconhece sozinho. Os dois textos
    falados podem ser trocados sem publicar: `agente_config.reuniao_texto_apresentacao` e `reuniao_texto_rodada`
    (vazio = o texto padrão do código). Cada um diz "aqui é o/a <nome>" + uma frase; o nome é procurado em `agente_config.reuniao_participantes`
    (`["Victor","Cinthia","Binho","Tito","Luzinho","Leo Young","Fabio Ferraz"]`, aceita um erro de letra). Falar na
    rodada = consentimento (o Sam avisa); a voz é dado pessoal sensível (LGPD). Apagar a voz de alguém:
    `delete from dp_rh.agente_vozes where nome = 'Fulano';`.
  - **Limite conhecido**: voz não cadastrada muito parecida com uma cadastrada pode ser atribuída a ela.
  - **Custo**: ~US$ 0,25 por hora de reunião (ElevenLabs Scribe), além da transcrição ao vivo.
  - **Teste interno** (sem cadastrar vozes nem fazer ata): `POST …/agente-reuniao?k=<portal_secret>`
    `{"acao":"teste_vozes","reuniao":"<id>"}` numa reunião que tenha gravação.
- **Diagnóstico**: `dp_rh.agente_reuniao_trechos` registra cada trecho (bytes, segundos, formato, resultado
  ok/vazio/alucinacao/erro, modelo, nível do microfone medido na página, navegador). Com `reuniao_diag_audio = '1'` o
  áudio dos trechos que **não** viraram texto fica guardado e some em 3 dias (desligar: `'0'`). Na página, 3 trechos
  seguidos sem texto mostram um aviso para chegar o aparelho mais perto.
  ```sql
  select id, criado_em, bytes, segundos, resultado, modelo, cliente->>'rms_max' rms, cliente->>'voz_ms' voz, texto
  from dp_rh.agente_reuniao_trechos order by id desc limit 30;
  ```
- **Testes internos** (sem gravar nem mandar WhatsApp): `POST …/agente-reuniao?k=<portal_secret>` com
  `{"acao":"teste_voz","texto":"…"}`, `{"acao":"teste_transcricao","audio_base64":"…","formato":"webm"}` ou
  `{"acao":"teste_ata","transcricao":"…"}`.
- **Limites conhecidos**: sem identificação de quem fala (a ata infere pelos nomes citados); com a tela apagada ou o app em
  segundo plano o navegador para o microfone (a página avisa e tem "Retomar"); a página não aparece na barra lateral do app
  Plus no computador (lista fixa no repositório `plus`) — entra pelo menu RH do portal.

## Ligar

1. Token da instância `sam`: já no banco (`agente_config.uazapi_token`). Secret `SAM_UAZAPI_TOKEN` é opcional
   (sobrepõe). Outros opcionais: `SAM_UAZAPI_URL`, `AGENTE_LLM_MODEL` (padrão `anthropic/claude-sonnet-5.5`; vale na
   reunião e como reserva do WhatsApp). Modelo do WhatsApp: `update dp_rh.agente_config set valor = '<modelo>' where
   chave = 'modelo_whatsapp'` (`''` volta ao Sonnet). Testar outro modelo sem trocar: modo teste com `"modelo": "…"`.
2. n8n: publicar **Agente RH — Sam (WhatsApp)**. Webhook da instância `sam` na uazapi → URL de produção do fluxo,
   evento **messages**, excluindo **wasSentByApi** e **sem** excluir grupos.
3. Grupo novo: adicionar o Sam e mandar **"Sam, oi"**. O grupo aparece pendente:
   ```sql
   select * from dp_rh.agente_grupos;
   update dp_rh.agente_grupos set ativo = true where chat_id = '…@g.us';
   ```

## Testar sem WhatsApp

`POST …/agente-whatsapp?teste=<teste_secret>` com `{"texto":"pergunta","nome":"Jéssica","grupo":"RH"}`
devolve a resposta e as consultas no corpo (não envia nem grava). Pelo banco:

```sql
select net.http_post(
  url := 'https://aoqsbusfrffapjglpqjk.supabase.co/functions/v1/agente-whatsapp?teste='
         || (select valor from dp_rh.agente_config where chave = 'teste_secret'),
  body := '{"texto":"quantos colaboradores ativos por unidade?"}'::jsonb,
  timeout_milliseconds := 120000);
-- depois: select status_code, content from net._http_response order by id desc limit 1;
```

## Acompanhar

```sql
-- conversas (pergunta, quem perguntou, resposta, SQL rodado, modelo, tokens, erros)
select telefone as conversa, papel, meta->>'autor_nome' as autor, texto, meta, criado_em
from dp_rh.agente_mensagens order by id desc limit 50;
-- grupos pendentes e falhas (guarda 7 dias)
select * from dp_rh.agente_webhook_log order by id desc limit 50;
```
