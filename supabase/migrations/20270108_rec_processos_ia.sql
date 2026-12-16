-- Recrutamento › Analítico › Fluxo de Etapas › Processos: leitor de PDF com IA.
--
-- O recrutador anexa a consulta processual (Jusbrasil) e a edge function processos-ia devolve a contagem por
-- tipo (Trabalhista, Cível, Criminal, Trânsito) e o resumo no padrão da base. A IA só preenche o formulário:
-- quem salva é o recrutador, pelo rec_processos_salvar de sempre. O PDF é lido e descartado (não é guardado).
--
-- 1) dp_rh.rec_processos_ia_config — o prompt e o limite de caracteres, editáveis sem novo deploy
--    (uma linha só, id = 1). Sem leitura direta: só a função abaixo lê.
-- 2) public.rec_processos_ia_contexto(p_id) — a porta da edge function, chamada com o login de quem usa:
--    confere página + botão "editar-candidato" (o modal só abre por ele) e devolve o nome do candidato
--    (para a IA conferir se o PDF é da pessoa certa) e a configuração.

create table if not exists dp_rh.rec_processos_ia_config (
  id             int primary key default 1 check (id = 1),
  prompt         text not null,
  max_chars      int  not null default 1200 check (max_chars between 300 and 4000),
  modelo         text,                       -- vazio = o padrão da função (PROCESSOS_LLM_MODEL ou o da escala)
  atualizado_em  timestamptz not null default now(),
  atualizado_por text
);
alter table dp_rh.rec_processos_ia_config enable row level security;
revoke all on dp_rh.rec_processos_ia_config from public, anon, authenticated;

-- Prompt padrão. {MAX} vira o max_chars. O exemplo é fictício.
insert into dp_rh.rec_processos_ia_config (id, prompt, max_chars, atualizado_por)
values (1, $prompt$Você lê o relatório de consulta processual (normalmente do Jusbrasil) de um candidato a emprego num restaurante e escreve o resumo que o RH guarda na ficha dele. O RH usa esse resumo para entender, em poucos segundos, que processos existem e em que situação estão. Escreva só o que está no documento: não invente processo, data, parte, valor nem desfecho. O que o documento não informar, diga que não informa.

QUEM É O CANDIDATO: o nome vem em CANDIDATO. Considere só os processos em que essa pessoa é parte (autora, ré, reclamante, reclamada, investigada ou acusada). Se o documento for de outra pessoa, diga isso em "avisos".

COMO ESCREVER O RESUMO
Português, tom neutro e objetivo, sem opinião. Texto corrido em parágrafos separados por uma linha em branco. Sem markdown, sem negrito, sem títulos. No máximo {MAX} caracteres contando os espaços.
Não use ele/ela: refira-se ao candidato pelo primeiro nome e prefira construções sem gênero ("figura como parte ré", "houve condenação").

1. Abertura, sempre neste formato:
"[Nome completo], [idade] anos, possui [N] processo(s) judicial(is) identificado(s) na consulta do Jusbrasil, sendo [X] em que figura como parte ré e [Y] em que figura como parte autora."
Sem idade no documento, tire "[idade] anos,". Se todos estiverem do mesmo lado, escreva "todos em que figura como parte ré" (ou "parte autora"). Números até dez por extenso.

2. Um parágrafo por processo, do mais recente para o mais antigo, começando por "1) ", "2) "...: ano de início, tipo (trabalhista, cível, criminal ou trânsito), a outra parte, o assunto em linguagem simples e a situação (em andamento, encerrado, arquivado, acordo, condenação, absolvição), com mês e ano do desfecho quando houver.
Com mais de 4 processos, não detalhe um por um: agrupe por tipo e assunto (ex.: "3) Seis ações cíveis de cobrança movidas por bancos entre 2015 e 2020, todas encerradas.") e detalhe só os que estão em andamento, os criminais e os trabalhistas.

3. Fechamento começando por "Conclusão: ", dizendo quantos estão em andamento e quantos encerrados e se há ou não condenação criminal.

Exemplo de forma (fictício):
"Ana Souza Lima, 31 anos, possui dois processos judiciais identificados na consulta do Jusbrasil, sendo um em que figura como parte ré e um em que figura como parte autora.

1) Processo trabalhista de 2024 movido por Ana contra a Restaurante Exemplo Ltda., pedindo horas extras e verbas rescisórias. Houve acordo homologado em março de 2025 e o processo foi arquivado.

2) Ação cível de cobrança de 2021 movida pelo Banco Exemplo S.A. por dívida de cartão de crédito. Encerrada em 2022 após o pagamento.

Conclusão: os dois processos estão encerrados e não há registro de condenação criminal."

O QUE NÃO ESCREVER
Número do processo, CPF, RG, endereço, telefone e e-mail. Não detalhe doença, diagnóstico, laudo ou lesão: escreva "questão de saúde" ou "benefício por incapacidade". Pessoa física que é a outra parte aparece como "uma pessoa física"; empresas e órgãos públicos, pelo nome.

TIPOS (para a contagem; cada processo conta em um tipo só)
- trabalhista: Justiça do Trabalho (reclamação trabalhista, como reclamante ou reclamada).
- criminal: inquérito, termo circunstanciado, ação penal, execução penal, medida protetiva, contravenção.
- transito: crime ou infração de trânsito (dirigir sem habilitação, embriaguez ao volante, acidente com vítima).
- civel: todo o resto (cobrança, consumidor, família, aluguel, INSS e previdenciário, execução fiscal, juizado especial cível).

SAÍDA: apenas JSON válido, sem nada fora dele, no formato
{"nome_no_documento":"...","total":0,"tipos":{"trabalhista":0,"civel":0,"criminal":0,"transito":0},"resumo":"...","avisos":["..."]}
"total" é a soma dos tipos. Se o documento não trouxer nenhum processo do candidato, devolva "total": 0 e "resumo": "". Em "avisos", frases curtas sobre o que o recrutador precisa conferir (nome diferente, trecho ilegível, documento que não é consulta processual); lista vazia se não houver nada.$prompt$, 1200, 'migration')
on conflict (id) do nothing;

create or replace function public.rec_processos_ia_contexto(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_por  text := public.rec_porta_botao('editar-candidato');
  v_nome text;
  c      dp_rh.rec_processos_ia_config%rowtype;
begin
  select nome into v_nome from dp_rh.rec_candidaturas where id = p_id;
  if not found then raise exception 'candidatura não encontrada'; end if;
  select * into c from dp_rh.rec_processos_ia_config where id = 1;
  if not found then raise exception 'configuração da leitura de processos não encontrada'; end if;
  return jsonb_build_object('nome', v_nome, 'prompt', c.prompt, 'max_chars', c.max_chars, 'modelo', c.modelo);
end $$;

revoke all on function public.rec_processos_ia_contexto(uuid) from public, anon;
grant execute on function public.rec_processos_ia_contexto(uuid) to authenticated, service_role;
