-- Folha de Pagamento › Etapa 1 da base de dados: competências, etapas do mês e trava de mês fechado.
-- Roteiro: git-claude/folha-base-de-dados.md. Sem dado de pessoa e sem valores.
--
-- 1) registro.*         — quem fez cada mudança (molde da skill controle-de-login-e-logs). Nasce aqui; por enquanto só as
--                         tabelas da Folha usam. A leitura pelo admin e a limpeza de 6 meses entram em outra migration.
-- 2) fechamento_folha.* — schema próprio da Folha, fora da API: a página só chega aqui pelas funções da Etapa 7.
-- 3) Mês fechado não muda: a trava fica no banco e vale também para as funções do portal.

-- ───────────── 1) Registro ─────────────
create schema if not exists registro;
revoke all on schema registro from public, anon, authenticated;

-- Quem fez: nome pelo login; sem login, o tipo de acesso.
create or replace function registro.quem()
returns text
language sql
stable
security definer
set search_path to 'tata_plus', 'public'
as $$
  select coalesce(
    tata_plus.meu_nome(),
    case
      when auth.jwt() ->> 'role' = 'anon'     then 'sem login'
      when auth.jwt() ->> 'email' is not null then 'login sem cadastro ativo'
      else 'sistema'
    end);
$$;

create or replace function registro.carimbar_atualizacao()
returns trigger
language plpgsql
security definer
set search_path to 'registro', 'public'
as $$
begin
  new.atualizado_em  := now();
  new.atualizado_por := registro.quem();
  return new;
end $$;

create table if not exists registro.movimentacoes (
  id        bigint generated always as identity primary key,
  quando    timestamptz not null default now(),
  tabela    text not null,          -- schema.tabela
  operacao  text not null,          -- insert, update, delete, truncate
  linha     jsonb,                  -- chave da linha
  quem      text not null,          -- registro.quem()
  matricula text,                   -- matrícula pelo login, quando houver
  mudou     jsonb                   -- update: {campo: {antes, depois}}; insert/delete: a linha inteira
);
create index if not exists movimentacoes_quando on registro.movimentacoes (quando);
create index if not exists movimentacoes_tabela on registro.movimentacoes (tabela, quando);
alter table registro.movimentacoes enable row level security;
revoke all on registro.movimentacoes from public, anon, authenticated;

create or replace function registro.registrar_movimentacao()
returns trigger
language plpgsql
security definer
set search_path to 'registro', 'public'
as $$
declare
  v_antes  jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  v_depois jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_mudou  jsonb;
begin
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(k, jsonb_build_object('antes', v_antes -> k, 'depois', v_depois -> k))
      into v_mudou
      from jsonb_object_keys(v_depois) k
     where (v_antes -> k) is distinct from (v_depois -> k)
       and k not in ('atualizado_em', 'atualizado_por');
    if v_mudou is null then
      return null;                                           -- nada mudou de verdade: não registra
    end if;
  else
    v_mudou := coalesce(v_depois, v_antes);
  end if;
  insert into registro.movimentacoes (tabela, operacao, linha, quem, matricula, mudou)
  values (tg_table_schema || '.' || tg_table_name,
          lower(tg_op),
          (select jsonb_object_agg(c, coalesce(v_depois, v_antes) -> c) from unnest(tg_argv) c),
          registro.quem(),
          tata_plus.minha_matricula(),
          v_mudou);
  return null;
end $$;

create or replace function registro.registrar_truncate()
returns trigger
language plpgsql
security definer
set search_path to 'registro', 'public'
as $$
begin
  insert into registro.movimentacoes (tabela, operacao, quem, matricula)
  values (tg_table_schema || '.' || tg_table_name, 'truncate', registro.quem(), tata_plus.minha_matricula());
  return null;
end $$;

revoke all on function registro.quem(), registro.carimbar_atualizacao(),
                       registro.registrar_movimentacao(), registro.registrar_truncate()
  from public, anon, authenticated;

-- ───────────── 2) Folha: meses e etapas ─────────────
create schema if not exists fechamento_folha;
revoke all on schema fechamento_folha from public, anon, authenticated;

create table if not exists fechamento_folha.competencias (
  competencia    text primary key,                    -- AAAA-MM
  inicio         date not null,
  fim            date not null,
  fechada        boolean not null default false,
  fechada_em     timestamptz,                         -- as duas saem do gatilho, pelo login
  fechada_por    text,
  atualizado_em  timestamptz,
  atualizado_por text,
  constraint competencias_formato       check (competencia ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  constraint competencias_periodo       check (inicio <= fim),
  constraint competencias_termina_no_mes check (extract(year from fim) * 100 + extract(month from fim)
                                               = replace(competencia, '-', '')::int),
  constraint competencias_sem_sobrepor  exclude using gist (daterange(inicio, fim, '[]') with &&)
);

create table if not exists fechamento_folha.etapas (
  competencia    text not null references fechamento_folha.competencias (competencia),
  etapa          text not null,
  concluida      boolean not null default false,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, etapa),
  constraint etapas_nome check (etapa in ('gorjeta', 'premiacao', 'lancamentos'))
);

alter table fechamento_folha.competencias enable row level security;
alter table fechamento_folha.etapas       enable row level security;

-- ───────────── 3) Trava de mês fechado ─────────────
-- Usada por toda gravação. Segura a linha do mês até o fim da gravação, para ninguém fechar o mês no meio dela.
create or replace function fechamento_folha.competencia_aberta(p_competencia text)
returns boolean
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_fechada boolean;
begin
  select c.fechada into v_fechada
    from fechamento_folha.competencias c
   where c.competencia = p_competencia
     for share;
  return coalesce(not v_fechada, false);              -- mês que não existe também não aceita gravação
end $$;

-- Tabelas do mês (com a coluna competencia): recusa qualquer mudança em mês fechado.
create or replace function fechamento_folha.travar_mes_fechado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if tg_op = 'TRUNCATE' then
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

-- O próprio mês: depois de fechado não reabre, não muda e não sai. Ao fechar, guarda quando e quem.
create or replace function fechamento_folha.travar_competencia()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if tg_op <> 'INSERT' and old.fechada then
    raise exception 'O mês % está fechado e não pode ser alterado.', old.competencia;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  new.fechada_em  := case when new.fechada then now() end;
  new.fechada_por := case when new.fechada then registro.quem() end;
  return new;
end $$;

create or replace trigger travar_competencia
  before insert or update or delete on fechamento_folha.competencias
  for each row execute function fechamento_folha.travar_competencia();
create or replace trigger travar_mes_fechado
  before insert or update or delete on fechamento_folha.etapas
  for each row execute function fechamento_folha.travar_mes_fechado();

create or replace trigger travar_truncate
  before truncate on fechamento_folha.competencias
  for each statement execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate
  before truncate on fechamento_folha.etapas
  for each statement execute function fechamento_folha.travar_mes_fechado();

-- Quem fez e histórico
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.competencias
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.competencias
  for each row execute function registro.registrar_movimentacao('competencia');
create or replace trigger registrar_truncate after truncate on fechamento_folha.competencias
  for each statement execute function registro.registrar_truncate();

create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.etapas
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.etapas
  for each row execute function registro.registrar_movimentacao('competencia', 'etapa');
create or replace trigger registrar_truncate after truncate on fechamento_folha.etapas
  for each statement execute function registro.registrar_truncate();

revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;

-- ───────────── 4) Meses em aberto ─────────────
-- Novembro/2026 foi a transição de 21–20 para 16–15. Os meses anteriores entram na Etapa 6, com a planilha.
insert into fechamento_folha.competencias (competencia, inicio, fim) values
  ('2026-11', '2026-10-21', '2026-11-15'),
  ('2026-12', '2026-11-16', '2026-12-15'),
  ('2027-01', '2026-12-16', '2027-01-15')
on conflict (competencia) do nothing;

insert into fechamento_folha.etapas (competencia, etapa)
select c.competencia, e.etapa
  from fechamento_folha.competencias c
 cross join (values ('gorjeta'), ('premiacao'), ('lancamentos')) e (etapa)
on conflict (competencia, etapa) do nothing;
