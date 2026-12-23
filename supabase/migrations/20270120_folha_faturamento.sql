-- Folha de Pagamento › tabelas da aba Faturamento.
-- Roteiro: git-claude/folha-base-de-dados.md (Etapa 3). Nenhum valor real neste arquivo: os números entram só no banco.
--
-- 1) fechamento_folha.faturamento_mes — o que se digita em "Lançar Faturamento": uma linha por mês e unidade.
-- 2) fechamento_folha.gorjeta_dia     — o serviço de cada dia. O "Valor do serviço" da aba é a soma dos dias do período.
--    "Serviço + repique", "Gorjeta dos colaboradores" e os percentuais não são guardados: saem da conta.
-- 3) Trava de mês fechado para tabelas por dia. E a trava da Etapa 1: esvaziar uma tabela agora espera quem estiver fechando um mês.

-- ───────────── 1) Tabelas ─────────────
create table if not exists fechamento_folha.faturamento_mes (
  competencia    text not null references fechamento_folha.competencias (competencia),
  unidade        text not null,
  bruto          numeric(14,2),
  liquido        numeric(14,2),
  salao          numeric(14,2),                       -- líquido do salão
  servico        numeric(14,2),                       -- só em mês antigo, importado sem o dia a dia; nos demais vale a soma de gorjeta_dia
  repique        numeric(14,2),
  retencao_pct   numeric,                             -- 30 = 30%
  pedidos        integer,                             -- pedidos do delivery
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, unidade),
  constraint faturamento_mes_unidade  check (unidade in ('Itaim', 'Pinheiros', 'Poke - Pinheiros')),
  constraint faturamento_mes_valores  check (least(bruto, liquido, salao, servico, repique, pedidos) >= 0),
  constraint faturamento_mes_retencao check (retencao_pct between 0 and 100),
  constraint faturamento_mes_poke     check (unidade <> 'Poke - Pinheiros' or num_nonnulls(servico, repique, retencao_pct) = 0)   -- não reparte gorjeta
);

create table if not exists fechamento_folha.gorjeta_dia (
  data           date not null,
  unidade        text not null,
  valor          numeric(14,2) not null,              -- serviço do dia, antes da retenção
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (data, unidade),
  constraint gorjeta_dia_unidade check (unidade in ('Itaim', 'Pinheiros')),   -- só quem reparte gorjeta
  constraint gorjeta_dia_valor   check (valor > 0)
);

alter table fechamento_folha.faturamento_mes enable row level security;
alter table fechamento_folha.gorjeta_dia     enable row level security;

-- ───────────── 2) Travas ─────────────
create or replace function fechamento_folha.travar_mes_fechado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if tg_op = 'TRUNCATE' then
    perform 1 from fechamento_folha.competencias for share;   -- espera quem estiver fechando um mês
    if exists (select 1 from fechamento_folha.competencias where fechada) then
      raise exception 'Há mês fechado: % não pode ser esvaziada.', tg_table_name;
    end if;
    return null;
  end if;
  if tg_op <> 'INSERT' and not fechamento_folha.competencia_aberta(old.competencia) then
    raise exception 'O mês % está fechado e não pode ser alterado.', old.competencia;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  if not fechamento_folha.competencia_aberta(new.competencia) then
    raise exception 'O mês % está fechado ou não existe.', new.competencia;
  end if;
  return new;
end $$;

-- Mês a que o dia pertence (do dia 16 ao dia 15); nulo = dia de um mês que ainda não foi aberto.
create or replace function fechamento_folha.mes_do_dia(p_data date)
returns text
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select c.competencia from fechamento_folha.competencias c where p_data between c.inicio and c.fim;
$$;

-- Para tabelas com a coluna data.
create or replace function fechamento_folha.travar_dia_fechado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if tg_op <> 'INSERT' and not fechamento_folha.competencia_aberta(fechamento_folha.mes_do_dia(old.data)) then
    raise exception 'O dia % é de um mês fechado e não pode ser alterado.', to_char(old.data, 'DD/MM/YYYY');
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  if not fechamento_folha.competencia_aberta(fechamento_folha.mes_do_dia(new.data)) then
    raise exception 'O dia % é de um mês fechado ou que ainda não foi aberto.', to_char(new.data, 'DD/MM/YYYY');
  end if;
  return new;
end $$;

create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.faturamento_mes
  for each row execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.faturamento_mes
  for each statement execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_dia_fechado before insert or update or delete on fechamento_folha.gorjeta_dia
  for each row execute function fechamento_folha.travar_dia_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.gorjeta_dia
  for each statement execute function fechamento_folha.travar_mes_fechado();

-- ───────────── 3) Quem fez e histórico ─────────────
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.faturamento_mes
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.faturamento_mes
  for each row execute function registro.registrar_movimentacao('competencia', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.faturamento_mes
  for each statement execute function registro.registrar_truncate();

create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.gorjeta_dia
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.gorjeta_dia
  for each row execute function registro.registrar_movimentacao('data', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.gorjeta_dia
  for each statement execute function registro.registrar_truncate();

revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;
