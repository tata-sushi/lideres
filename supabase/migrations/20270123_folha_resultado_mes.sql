-- Folha de Pagamento › resultado de cada pessoa no mês (a "foto").
-- Roteiro: git-claude/folha-base-de-dados.md (Etapa 6). Nenhum dado real neste arquivo: nomes e valores entram só no banco.
--
-- fechamento_folha.resultado_mes — uma linha por mês, pessoa e unidade (quem trocou de unidade no mês tem uma em cada).
--   Mês antigo vem da planilha (origem 'importado'); mês novo será gravado ao fechar (origem 'calculado').
--   Nasce só com as colunas da gorjeta, todas obrigatórias. As do prêmio e do banco de horas entram com a aba Premiação,
--   para não existir coluna vazia. Só a demissão pode faltar: vazia = a pessoa não saiu.

create table if not exists fechamento_folha.resultado_mes (
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,                       -- 99999 = extras (parte da gorjeta que não é de uma pessoa)
  unidade        text not null,
  nome           text not null,
  departamento   text not null,
  cargo          text not null,                       -- os três são os daquele mês, não os de hoje
  ponto_gorjeta  numeric not null,                    -- 0 = não participa da gorjeta
  gorjeta        numeric(14,2) not null,              -- total do mês, depois da retenção, sem 13º, férias e encargos
  admissao       date,
  demissao       date,
  origem         text not null,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, unidade),
  constraint resultado_mes_textos   check (least(length(btrim(matricula)), length(btrim(unidade)), length(btrim(nome)), length(btrim(departamento)), length(btrim(cargo))) > 0),
  constraint resultado_mes_valores  check (least(ponto_gorjeta, gorjeta) >= 0),
  constraint resultado_mes_gorjeta  check (gorjeta = 0 or (ponto_gorjeta > 0 and unidade in ('Itaim', 'Pinheiros'))),   -- só recebe quem tem ponto, em loja que reparte
  constraint resultado_mes_admissao check (admissao is not null or matricula = '99999'),
  constraint resultado_mes_demissao check (demissao >= admissao),
  constraint resultado_mes_origem   check (origem in ('importado', 'calculado'))
);

alter table fechamento_folha.resultado_mes enable row level security;

-- Mês fechado não muda.
create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.resultado_mes
  for each row execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.resultado_mes
  for each statement execute function fechamento_folha.travar_mes_fechado();

-- Quem fez e histórico.
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.resultado_mes
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.resultado_mes
  for each row execute function registro.registrar_movimentacao('competencia', 'matricula', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.resultado_mes
  for each statement execute function registro.registrar_truncate();

revoke all on fechamento_folha.resultado_mes from public, anon, authenticated;
