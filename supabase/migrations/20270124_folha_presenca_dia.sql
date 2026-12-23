-- Folha de Pagamento › apuração do dia: quem ficou fora da divisão da gorjeta em cada dia, e por quê.
-- Roteiro: git-claude/folha-base-de-dados.md (Etapa 3). Nenhum dado real neste arquivo: pessoas e dias entram só no banco.
--
-- fechamento_folha.presenca_dia — só as exceções. Sem linha = presente, com os pontos do mês (resultado_mes.ponto_gorjeta).
--   Uma linha por dia, pessoa e unidade. Quem trocou de unidade no mês aparece nas duas: o dia em que não estava em uma é TRO nela.
--   Mês antigo vem da planilha (origem 'importado'). Todas as colunas são obrigatórias.
--
--   F  falta          A  atestado      FO  folga                      ADM  antes de começar na empresa
--   S  suspensão      L  licença       AF  afastamento                DEM  depois de sair da empresa
--   P  presente, com a pontuação de pontos                            TRO  em outra unidade, ou em cargo sem gorjeta

create table if not exists fechamento_folha.presenca_dia (
  data           date not null,
  matricula      text not null,
  unidade        text not null,                       -- unidade cuja divisão está sendo apurada
  codigo         text not null,
  pontos         numeric not null default 0,          -- com quantos pontos entrou na divisão do dia; 0 = ficou fora
  origem         text not null,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (data, matricula, unidade),
  constraint presenca_dia_matricula check (length(btrim(matricula)) > 0),
  constraint presenca_dia_unidade   check (unidade in ('Itaim', 'Pinheiros')),   -- só quem reparte gorjeta
  constraint presenca_dia_codigo    check (codigo in ('F', 'S', 'A', 'L', 'AF', 'FO', 'ADM', 'DEM', 'TRO', 'P')),
  constraint presenca_dia_pontos    check (pontos >= 0 and (codigo = 'P') = (pontos > 0)),
  constraint presenca_dia_origem    check (origem in ('ausencias', 'sancoes', 'manual', 'importado'))
);

alter table fechamento_folha.presenca_dia enable row level security;

-- Mês fechado não muda.
create or replace trigger travar_dia_fechado before insert or update or delete on fechamento_folha.presenca_dia
  for each row execute function fechamento_folha.travar_dia_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.presenca_dia
  for each statement execute function fechamento_folha.travar_mes_fechado();

-- Quem fez e histórico.
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.presenca_dia
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.presenca_dia
  for each row execute function registro.registrar_movimentacao('data', 'matricula', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.presenca_dia
  for each statement execute function registro.registrar_truncate();

revoke all on fechamento_folha.presenca_dia from public, anon, authenticated;
