-- Folha de Pagamento › aba Lançamentos: os recados que o RH envia à contabilidade. Roteiro: git-claude/folha-base-de-dados.md (Etapa 5).
-- Nenhum dado de pessoa e nenhum valor neste arquivo: tudo é lido no banco ou preenchido na página.
--
-- 1) lancamento_tipos, lancamentos, correcoes, admissao_descontos, envios e premio_enviado — o que foi lançado e o que já foi enviado.
-- 2) horas_contrato() e banco_horas_mes() — as horas mensais do contrato, o saldo do RHID que dá para pagar no mês e as horas já escolhidas de cada pessoa.
-- 3) variavel_pessoa() e folha_premio_gorjeta() — Prêmio + Gorjeta passa a somar banco de horas e bonificação e a mostrar o saldo a pagar.
-- 4) pagamento_pessoa() — a única conta do que cada pessoa recebe no mês.
-- 5) itens_mes() — cada recado, com o texto que vai para a contabilidade.
-- 6) folha_fechamento() — uma leitura só para as abas Lançamentos, Fechamento e KPIs.
-- 7) as gravações: horas a pagar, lançamentos, correções, admissão e envio.

-- Para se alguém mudou no banco as funções que este arquivo troca. Depois, guarda o que as abas leem hoje: nada nelas pode mudar.
do $$
declare v_mudou text;
begin
  select string_agg(v.nome, ', ') into v_mudou
    from (values ('fechamento_folha.equipe_mes(text)', '7d8628d149841b1384d0d2932b6369ed'), ('fechamento_folha.variavel_pessoa(text)', '69b7be774896d4f6f8198808ee28264a'),
                 ('tata_plus.folha_premio_gorjeta(text, integer)', '122c354508c0f46f2d883bd54f2d9bec')) v(nome, marca)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(v.nome) and md5(p.prosrc) = v.marca);
  if v_mudou is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_mudou; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select tata_plus.folha_premiacao() as premiacao, tata_plus.folha_premio_gorjeta(null, 1000) as variavel, tata_plus.folha_gorjeta('2026-12') as dezembro, tata_plus.folha_gorjeta('2027-01') as janeiro;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────── 1) Tabelas ─────────────
create table if not exists fechamento_folha.lancamento_tipos (
  id             text primary key,
  nome           text not null,
  grupo          text not null,                       -- coluna do fechamento em que entra
  sentido        integer generated always as (case grupo when 'extras' then 1 else -1 end) stored,   -- 1 soma, -1 desconta
  em_horas       boolean not null default false,      -- lançado em horas: o valor sai do salário
  entra_bch      boolean not null default false,      -- aparece também em Prêmio + Gorjeta
  tem_encargo    boolean not null default false,      -- FGTS e INSS: com encargo soma em banco de horas; sem, em bonificação
  ordem          integer not null,
  ativo          boolean not null default true,
  atualizado_em  timestamptz,
  atualizado_por text,
  constraint lancamento_tipos_grupo check (grupo in ('extras', 'descontos', 'adiantamentos'))
);
insert into fechamento_folha.lancamento_tipos (id, nome, grupo, em_horas, entra_bch, tem_encargo, ordem) values
  ('banco',        'Banco de horas',       'extras',        true,  true,  true,  1),
  ('extra',        'Hora extra',           'extras',        false, false, false, 2),
  ('feriado',      'Feriado trabalhado',   'extras',        false, false, false, 3),
  ('bonus',        'Bonificação',          'extras',        false, true,  false, 4),
  ('reembolso',    'Reembolso',            'extras',        false, false, false, 5),
  ('horas',        'Desconto de horas',    'descontos',     false, false, false, 6),
  ('uniforme',     'Desconto de uniforme', 'descontos',     false, false, false, 7),
  ('falta',        'Desconto de falta',    'descontos',     false, false, false, 8),
  ('desconto',     'Outro desconto',       'descontos',     false, false, false, 9),
  ('adiantamento', 'Adiantamento',         'adiantamentos', false, false, false, 10)
on conflict do nothing;

-- Um por arquivo gerado. atualizado_em e atualizado_por dizem quando e quem.
create table if not exists fechamento_folha.envios (
  competencia    text not null references fechamento_folha.competencias (competencia),
  numero         integer not null check (numero > 0),
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, numero)
);

-- Nas três tabelas de recados: envio nulo = falta enviar; texto = o que a contabilidade recebeu, gravado no envio.
create table if not exists fechamento_folha.lancamentos (
  id             bigint generated always as identity primary key,
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,
  tipo_id        text not null references fechamento_folha.lancamento_tipos (id),
  minutos        integer,                             -- só nos tipos em horas
  horas_mes      integer,                             -- idem: horas mensais do contrato usadas no valor
  valor          numeric(14,2) not null,
  obs            text,
  envio          integer,
  texto          text,
  atualizado_em  timestamptz,
  atualizado_por text,
  foreign key (competencia, envio) references fechamento_folha.envios (competencia, numero),
  constraint lancamentos_valor check (valor > 0 and coalesce(minutos > 0 and horas_mes > 0, minutos is null and horas_mes is null)),
  constraint lancamentos_envio check ((envio is null) = (texto is null))
);
create index if not exists lancamentos_pessoa on fechamento_folha.lancamentos (competencia, matricula);

-- Só recado: não muda o cadastro.
create table if not exists fechamento_folha.correcoes (
  id             bigint generated always as identity primary key,
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,
  campo          text not null,
  de             text,                                -- nulo = não havia nada no cadastro
  para           text,
  obs            text,
  envio          integer,
  texto          text,
  atualizado_em  timestamptz,
  atualizado_por text,
  foreign key (competencia, envio) references fechamento_folha.envios (competencia, numero),
  constraint correcoes_campo check (campo in ('cargo', 'unidade', 'depto', 'cc', 'salario', 'vt', 'outro')),
  constraint correcoes_recado check (case when campo = 'outro' then obs is not null else para is not null end),
  constraint correcoes_envio check ((envio is null) = (texto is null))
);
create index if not exists correcoes_pessoa on fechamento_folha.correcoes (competencia, matricula);
create unique index if not exists correcoes_uma_a_enviar on fechamento_folha.correcoes (competencia, matricula, campo) where envio is null and campo <> 'outro';

-- Só quem teve um desconto desmarcado ou já foi enviado. Sem linha: os três marcados, a enviar.
create table if not exists fechamento_folha.admissao_descontos (
  competencia     text not null references fechamento_folha.competencias (competencia),
  matricula       text not null,
  assistencial    boolean not null default true,
  vale_refeicao   boolean not null default true,
  vale_transporte boolean not null default true,
  envio           integer,
  texto           text,
  atualizado_em   timestamptz,
  atualizado_por  text,
  primary key (competencia, matricula),
  foreign key (competencia, envio) references fechamento_folha.envios (competencia, numero),
  constraint admissao_descontos_envio check ((envio is null) = (texto is null))
);

-- O prêmio que a contabilidade tem de cada pessoa. texto só quando foi como "Alterar valor de premiação".
create table if not exists fechamento_folha.premio_enviado (
  competencia    text not null,
  matricula      text not null,
  envio          integer not null,
  valor          numeric(14,2) not null check (valor >= 0),
  texto          text,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, envio),
  foreign key (competencia, envio) references fechamento_folha.envios (competencia, numero)
);

-- O que já foi enviado não muda nem sai.
create or replace function fechamento_folha.travar_enviado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if coalesce(to_jsonb(old) ->> 'envio', to_jsonb(old) ->> 'numero') is not null then
    raise exception 'Este item já foi enviado à contabilidade e não pode mudar.';
  end if;
  return coalesce(new, old);
end $$;

-- As mesmas proteções das outras tabelas da Folha: acesso fechado, trava de mês, quem fez e histórico.
do $$
declare v_t text; v_chave text;
begin
  for v_t, v_chave in values ('lancamento_tipos', $k$'id'$k$), ('envios', $k$'competencia', 'numero'$k$), ('lancamentos', $k$'competencia', 'id'$k$), ('correcoes', $k$'competencia', 'id'$k$),
                             ('admissao_descontos', $k$'competencia', 'matricula'$k$), ('premio_enviado', $k$'competencia', 'matricula', 'envio'$k$) loop
    execute format('alter table fechamento_folha.%I enable row level security', v_t);
    if v_t <> 'lancamento_tipos' then
      execute format('create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.%I for each row execute function fechamento_folha.travar_mes_fechado()', v_t);
      execute format('create or replace trigger travar_enviado before update or delete on fechamento_folha.%I for each row execute function fechamento_folha.travar_enviado()', v_t);
      execute format('create or replace trigger travar_truncate before truncate on fechamento_folha.%I for each statement execute function fechamento_folha.travar_mes_fechado()', v_t);
    end if;
    execute format('create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.%I for each row execute function registro.carimbar_atualizacao()', v_t);
    execute format('create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.%I for each row execute function registro.registrar_movimentacao(%s)', v_t, v_chave);
    execute format('create or replace trigger registrar_truncate after truncate on fechamento_folha.%I for each statement execute function registro.registrar_truncate()', v_t);
  end loop;
end $$;

-- ───────────── 2) Salário na equipe e banco de horas ─────────────
-- Igual à de antes, com o salário do cargo no fim.
drop function if exists fechamento_folha.equipe_mes(text);
create function fechamento_folha.equipe_mes(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, ponto_gorjeta numeric, ponto_premio numeric,
               inicio date, fim date, admissao date, demissao date, salario numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo, coalesce(b.cargo_id, k.cargo_id) is not null,
         coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0), coalesce(b.ponto_premio, k.ponto_premio, 0),
         b.inicio, b.fim, p.data_admissao, case when p.status = 'Inativo' then p.data_demissao end, coalesce(b.salario_fixo, k.salario_fixo)
    from fechamento_folha.pessoa_mes b
    join tata_plus.profiles p on p.matricula = b.matricula
    left join lateral (select c.cargo_id, c.ponto_gorjeta, c.ponto_premio, c.salario_fixo from dp_rh.cargos c
                        where b.cargo_id is null
                          and fechamento_folha.chave_cargo(c.cargo_id) = fechamento_folha.chave_cargo(b.cargo || '-' || b.departamento || '-' || b.unidade)
                        order by c.cargo_id limit 1) k on true
   where b.competencia = p_competencia;
$$;

-- 90 vira 1:30
create or replace function fechamento_folha.horas(p_minutos integer)
returns text
language sql
immutable
set search_path to 'pg_temp'
as $$ select p_minutos / 60 || ':' || lpad((p_minutos % 60)::text, 2, '0') $$;

-- Horas mensais do contrato da pessoa em um dia: 210, 150 ou 220. Ainda não existe esse cadastro: sai da jornada do último dia com jornada no RHID,
-- por pessoa, porque há cargos com contratos diferentes. 8:24 por dia = 210; 6:00 e 5:00 = 150; 7:20 e 8:48 = 220. Outra jornada: nulo.
create or replace function fechamento_folha.horas_contrato(p_matricula text, p_dia date)
returns integer
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select case when d.previsto_min = 504 then 210 when d.previsto_min in (360, 300) then 150 when d.previsto_min in (440, 528) then 220 end
    from dp_rh.ponto_dia d where d.matricula = p_matricula and d.data <= p_dia and d.previsto_min > 0 order by d.data desc limit 1;
$$;

-- Salário ÷ horas mensais do contrato × 1,5 × horas, arredondado só no fim.
create or replace function fechamento_folha.valor_horas(p_salario numeric, p_horas_mes integer, p_minutos integer)
returns numeric
language sql
immutable
set search_path to 'pg_temp'
as $$ select round(p_salario * 1.5 * p_minutos / (p_horas_mes * 60), 2) $$;

-- De que dia é o saldo do banco de horas do mês: o último do período ou, antes dele, o último que o RHID já mandou.
create or replace function fechamento_folha.dia_do_saldo(p_competencia text)
returns date
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select case when u.dia >= c.fim then c.fim else u.dia end
    from fechamento_folha.competencias c cross join (select max(d.data) as dia from dp_rh.ponto_dia d) u where c.competencia = p_competencia;
$$;

-- Horas que a página pagou em meses anteriores e o RHID ainda não baixou: continuam no saldo dele e não podem ser pagas de novo.
-- Baixa = bh_ajustado_min negativo, depois do fim do mês pago. O que sobra de uma baixa não abate o que for pago mais tarde.
-- Feriado trabalhado e pago também é baixado ali, com os minutos do feriado ou da soma de feriados seguidos: essa baixa não conta.
create or replace function fechamento_folha.horas_sem_baixa(p_competencia text, p_matricula text default null)
returns table (matricula text, minutos integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with pago as materialized (
    select l.matricula, l.competencia, sum(l.minutos) as minutos from fechamento_folha.lancamentos l
     where l.minutos > 0 and l.competencia < p_competencia and (p_matricula is null or l.matricula = p_matricula) group by l.matricula, l.competencia
  ),
  quem as (select distinct p.matricula from pago p),
  mes as (                                            -- a baixa de cada mês vale até o fim do seguinte; a do último, até o dia do saldo
    select c.competencia, c.fim, lead(c.fim, 1, fechamento_folha.dia_do_saldo(p_competencia)) over (order by c.competencia) as ate
      from fechamento_folha.competencias c where c.competencia >= '2027-01' and c.competencia < p_competencia
  ),
  feriado as (
    select h.matricula, h.data_feriado as data, substring(h.horas from '^([0-9]+)h')::integer * 60 + coalesce(substring(h.horas from 'h([0-9]+)m')::integer, 0) as minutos
      from dp_rh.feriados_horas h join quem q on q.matricula = h.matricula where h.decisao = 'Pagamento'
  ),
  feriados as (                                       -- um só ou vários seguidos, baixados de uma vez
    select a.matricula, z.data, (select sum(x.minutos) from feriado x where x.matricula = a.matricula and x.data between a.data and z.data) as minutos
      from feriado a join feriado z on z.matricula = a.matricula and z.data between a.data and a.data + 62
  ),
  baixa as (                                          -- vez: cada feriado explica uma baixa só
    select d.matricula, d.data, -d.bh_ajustado_min as minutos, row_number() over (partition by d.matricula, d.bh_ajustado_min order by d.data) as vez
      from dp_rh.ponto_dia d join quem q on q.matricula = d.matricula where d.bh_ajustado_min < 0
  ),
  banco as (
    select b.* from baixa b where b.vez > (select count(*) from feriados f where f.matricula = b.matricula and f.minutos = b.minutos and f.data <= b.data)
  ),
  conta as (
    select q.matricula, m.competencia, coalesce(p.minutos, 0) - coalesce((select sum(b.minutos) from banco b where b.matricula = q.matricula and b.data > m.fim and b.data <= m.ate), 0) as falta
      from quem q cross join mes m left join pago p on p.matricula = q.matricula and p.competencia = m.competencia
  )
  select s.matricula, (sum(s.falta) - least(0, min(s.corrido)))::integer
    from (select c.*, sum(c.falta) over (partition by c.matricula order by c.competencia) as corrido from conta c) s
   group by s.matricula;
$$;

-- Banco de horas de cada pessoa no mês, em minutos.
-- saldo: o do RHID no dia do saldo, menos o que já foi enviado neste mês e o que a página pagou antes e ainda não teve baixa. Nunca negativo.
-- pagar: escolhido e ainda não enviado; não sai do saldo. demissao: só de quem saiu até o fim do período, com saldo zero (sai na rescisão).
-- valor_hora: com os 50%, sem arredondar; nulo quando falta o salário do cargo ou a jornada.
create or replace function fechamento_folha.banco_horas_mes(p_competencia text, p_matricula text default null)
returns table (matricula text, nome text, saldo integer, pagar integer, enviado integer, salario numeric, horas_mes integer, valor_hora numeric, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.fim, fechamento_folha.dia_do_saldo(c.competencia) as dia from fechamento_folha.competencias c where c.competencia = p_competencia),
  pessoa as (
    select distinct on (e.matricula) e.matricula, e.nome, e.salario, case when e.demissao <= mes.fim then e.demissao end as demissao
      from mes cross join fechamento_folha.equipe_mes(p_competencia) e where p_matricula is null or e.matricula = p_matricula order by e.matricula, e.inicio desc
  ),
  lancado as (
    select l.matricula, sum(l.minutos) filter (where l.envio is null) as pagar, sum(l.minutos) filter (where l.envio is not null) as enviado
      from fechamento_folha.lancamentos l where l.competencia = p_competencia and l.minutos > 0 group by l.matricula
  )
  select p.matricula, p.nome, case when p.demissao is null then greatest(0, coalesce(r.bh_final_min, 0) - coalesce(l.enviado, 0) - coalesce(a.minutos, 0)) else 0 end::integer,
         coalesce(l.pagar, 0)::integer, coalesce(l.enviado, 0)::integer, p.salario, h.horas_mes, case when p.salario > 0 then p.salario * 1.5 / h.horas_mes end, p.demissao
    from pessoa p
    cross join mes
    cross join lateral (select fechamento_folha.horas_contrato(p.matricula, mes.dia) as horas_mes) h
    left join lateral (select d.bh_final_min from dp_rh.ponto_dia d where d.matricula = p.matricula and d.data <= mes.dia order by d.data desc limit 1) r on true
    left join lancado l on l.matricula = p.matricula
    left join fechamento_folha.horas_sem_baixa(p_competencia, p_matricula) a on a.matricula = p.matricula;
$$;

-- Os lançamentos do mês, com o tipo. O valor das horas ainda não enviadas segue o salário e o contrato de hoje; no envio, fica gravado.
create or replace function fechamento_folha.lancamentos_mes(p_competencia text)
returns table (id bigint, matricula text, tipo_id text, nome text, grupo text, sentido integer, em_horas boolean, entra_bch boolean, tem_encargo boolean,
               minutos integer, horas_mes integer, valor numeric, obs text, envio integer, texto text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with dia as materialized (select fechamento_folha.dia_do_saldo(p_competencia) as dia),
  salario as (select distinct on (e.matricula) e.matricula, e.salario from fechamento_folha.equipe_mes(p_competencia) e order by e.matricula, e.inicio desc)
  select l.id, l.matricula, l.tipo_id, t.nome, t.grupo, t.sentido, t.em_horas, t.entra_bch, t.tem_encargo, l.minutos, coalesce(h.horas_mes, l.horas_mes),
         coalesce(nullif(fechamento_folha.valor_horas(s.salario, h.horas_mes, l.minutos), 0), l.valor), l.obs, l.envio, l.texto
    from fechamento_folha.lancamentos l
    join fechamento_folha.lancamento_tipos t on t.id = l.tipo_id
    cross join dia
    left join salario s on s.matricula = l.matricula
    left join lateral (select fechamento_folha.horas_contrato(l.matricula, dia.dia) as horas_mes) h on l.minutos > 0 and l.envio is null
   where l.competencia = p_competencia;
$$;

-- ───────────── 3) Prêmio + Gorjeta com os lançamentos ─────────────
-- Uma linha por pessoa e unidade: quem tem pontos de gorjeta ou de prêmio, banco de horas ou bonificação. Mês gravado: a foto, com nulo no
-- que ainda não foi importado. Mês aberto: as mesmas contas das outras abas. Banco de horas e bonificação de quem trocou de unidade são
-- divididos pelos dias em cada uma.
create or replace function fechamento_folha.variavel_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, admissao date, demissao date, pontos numeric, dias integer, dias_periodo integer,
               gorjeta numeric, premio numeric, banco_horas numeric, bonificacao numeric, total numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.competencia, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  lancado as (
    select l.matricula, coalesce(sum(l.valor) filter (where l.tem_encargo), 0) as banco, coalesce(sum(l.valor) filter (where not l.tem_encargo), 0) as bonus
      from mes cross join lateral fechamento_folha.lancamentos_mes(mes.competencia) l where not mes.gravado and l.entra_bch group by l.matricula
  ),
  equipe as (
    select distinct on (x.matricula, x.unidade) x.*, sum(x.fim - x.inicio + 1) over (partition by x.matricula, x.unidade) as aqui
      from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where not mes.gravado order by x.matricula, x.unidade, x.inicio desc
  ),
  parte as (                                          -- até onde vão os dias da pessoa ao fim desta unidade: a última fica com a sobra de centavos
    select e.*, sum(e.aqui) over (partition by e.matricula order by e.inicio) as ate, sum(e.aqui) over (partition by e.matricula) as todos from equipe e
  ),
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.admissao, r.demissao, r.ponto_premio as pontos, r.gorjeta, r.premio, r.banco_horas, r.bonificacao
      from mes join fechamento_folha.resultado_mes r on mes.gravado and r.competencia = mes.competencia
    union all
    select e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.admissao, e.demissao, e.ponto_premio, coalesce(g.gorjeta, 0), coalesce(p.premio, 0),
           coalesce(round(l.banco * e.ate / e.todos, 2) - round(l.banco * (e.ate - e.aqui) / e.todos, 2), 0),
           coalesce(round(l.bonus * e.ate / e.todos, 2) - round(l.bonus * (e.ate - e.aqui) / e.todos, 2), 0)
      from parte e
      left join lancado l on l.matricula = e.matricula
      left join (select x.* from mes cross join lateral fechamento_folha.gorjeta_pessoa(mes.competencia) x where not mes.gravado) g on g.matricula = e.matricula and g.unidade = e.unidade
      left join (select x.* from mes cross join lateral fechamento_folha.premio_pessoa(mes.competencia) x where not mes.gravado) p on p.matricula = e.matricula and p.unidade = e.unidade
     where e.ponto_gorjeta > 0 or e.ponto_premio > 0 or l.matricula is not null
  )
  select q.matricula, q.nome, q.unidade, q.departamento, q.cargo, q.admissao, q.demissao, q.pontos, d.dias, d.dias_periodo, q.gorjeta, q.premio, q.banco_horas, q.bonificacao,
         q.gorjeta + coalesce(q.premio, 0) + coalesce(q.banco_horas, 0) + coalesce(q.bonificacao, 0)
    from gente q
    left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade;
$$;

-- A de antes, com o banco de horas a pagar.
create or replace function tata_plus.folha_premio_gorjeta(p_competencia text default null, p_meses integer default 13)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub   text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', (select count(*) from fechamento_folha.competencias k where k.competencia <= c.competencia),
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null)) order by k.competencia)
                from fechamento_folha.competencias k
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true),
    'linhas', (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', v.demissao, 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia <= c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral fechamento_folha.variavel_pessoa(m.competencia) v
                where v_todas or v.matricula = any(v_sub)),
    'transferencias', (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))),
    -- só no mês aberto, de janeiro/2027 em diante: quem tem horas para pagar, escolhidas ou enviadas
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where b.demissao is null and b.saldo + b.pagar + b.enviado > 0 and (v_todas or b.matricula = any(v_sub)))) end);
end $$;

-- ───────────── 4) O que cada pessoa recebe ─────────────
-- Uma linha por pessoa, na unidade em que terminou o mês. partes: uma por unidade, com o que explica a gorjeta e o prêmio.
-- Total = fixo + gorjeta + prêmio + extras − descontos − adiantamentos, antes de INSS e IRRF.
-- dias: os da pessoa na empresa, para o fixo. partes[].dias: os que contam para o prêmio, sem INSS, suspensão de contrato e licença-maternidade.
create or replace function fechamento_folha.pagamento_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, admissao date, demissao date, dias integer, dias_periodo integer, salario numeric,
               fixo numeric, gorjeta numeric, premio numeric, extras numeric, descontos numeric, adiantamentos numeric, total numeric, partes jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.fim - c.inicio + 1 as dias from fechamento_folha.competencias c where c.competencia = p_competencia),
  equipe as materialized (select e.*, e.fim - e.inicio + 1 as dias from fechamento_folha.equipe_mes(p_competencia) e),
  pessoa as (
    select distinct on (e.matricula) e.*, sum(e.dias) over (partition by e.matricula) as na_empresa, sum(e.salario * e.dias) over (partition by e.matricula) as fixo
      from equipe e order by e.matricula, e.inicio desc
  ),
  parte as (
    select q.matricula, coalesce(sum(g.gorjeta), 0) as gorjeta, coalesce(sum(p.premio), 0) as premio,
           jsonb_agg(jsonb_build_object('unidade', q.unidade, 'dias', d.dias, 'presentes', coalesce(a.dias, 0), 'pontos_gorjeta', case when q.unidade in ('Itaim', 'Pinheiros') then q.ponto_gorjeta else 0 end,
                                        'gorjeta', coalesce(g.gorjeta, 0), 'pontos_premio', q.ponto_premio, 'valor_ponto', r.valor_ponto, 'premio_descontos', coalesce(p.descontos, 0),
                                        'premio_bonus', coalesce(p.bonus, 0), 'zerado_por', p.zerado_por, 'falta_apurar', coalesce(p.falta_apurar, false), 'premio', coalesce(p.premio, 0)) order by q.inicio) as partes
      from (select distinct on (e.matricula, e.unidade) e.* from equipe e order by e.matricula, e.unidade, e.inicio desc) q
      left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade
      left join fechamento_folha.gorjeta_pessoa(p_competencia) g on g.matricula = q.matricula and g.unidade = q.unidade
      left join fechamento_folha.premio_pessoa(p_competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
      left join (select x.matricula, x.unidade, count(*) as dias from fechamento_folha.apuracao(p_competencia) x where x.pontos > 0 group by x.matricula, x.unidade) a on a.matricula = q.matricula and a.unidade = q.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = q.unidade
     group by q.matricula
  ),
  lancado as (
    select l.matricula, sum(l.valor) filter (where l.grupo = 'extras') as extras, sum(l.valor) filter (where l.grupo = 'descontos') as descontos, sum(l.valor) filter (where l.grupo = 'adiantamentos') as adiantamentos
      from fechamento_folha.lancamentos_mes(p_competencia) l group by l.matricula
  )
  select p.matricula, p.nome, p.unidade, p.departamento, p.cargo, p.admissao, p.demissao, p.na_empresa::integer, mes.dias, p.salario,
         v.fixo, q.gorjeta, q.premio, v.extras, v.descontos, v.adiantamentos, v.fixo + q.gorjeta + q.premio + v.extras - v.descontos - v.adiantamentos, q.partes
    from pessoa p
    cross join mes
    join parte q on q.matricula = p.matricula
    left join lancado l on l.matricula = p.matricula
    cross join lateral (select round(coalesce(p.fixo, 0) / mes.dias, 2) as fixo, coalesce(l.extras, 0) as extras, coalesce(l.descontos, 0) as descontos, coalesce(l.adiantamentos, 0) as adiantamentos) v;
$$;

-- ───────────── 5) Os recados ─────────────
-- 2750 vira 2.750,00. Para quem não pode ver os valores: •••
create or replace function fechamento_folha.reais(p_valor numeric, p_mostra boolean)
returns text
language sql
immutable
set search_path to 'pg_temp'
as $$ select case when p_mostra then translate(to_char(p_valor, 'FM999,999,999,990.00'), ',.', '.,') else '•••' end $$;

-- Tudo o que foi ou vai para a contabilidade, com o texto do arquivo. O que já foi enviado sai como foi gravado.
-- p_valores falso: sem nenhum valor em R$, nem no texto.
create or replace function fechamento_folha.itens_mes(p_competencia text, p_valores boolean)
returns table (matricula text, envio integer, item jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.* from fechamento_folha.competencias c where c.competencia = p_competencia),
  recado as (
    select l.matricula, l.envio, l.texto as enviado,
           case when l.em_horas then 'Pagamento banco de horas 50% ' || fechamento_folha.horas(l.minutos) else l.nome || ' ' || fechamento_folha.reais(l.valor, p_valores) end || coalesce(' (' || l.obs || ')', '') as texto,
           jsonb_build_object('origem', 'lancamento', 'aba', 'Lançamentos', 'id', l.id, 'tipo', l.tipo_id, 'nome', l.nome, 'sentido', l.sentido, 'minutos', l.minutos, 'horas_mes', l.horas_mes, 'valor', case when p_valores then l.valor end, 'obs', l.obs) as item
      from fechamento_folha.lancamentos_mes(p_competencia) l
    union all
    select c.matricula, c.envio, c.texto,
           case c.campo when 'outro' then c.obs
                        when 'vt'    then c.para || ' vale-transporte (6%)' || coalesce(' (' || c.obs || ')', '')
                        else 'Corrigir ' || lower(k.nome) || coalesce(': ' || v.de, '') || ' para ' || v.para || coalesce(' (' || c.obs || ')', '') end,
           jsonb_build_object('origem', 'correcao', 'aba', 'Lançamentos', 'id', c.id, 'campo', c.campo, 'nome', k.nome, 'de', case when p_valores or c.campo <> 'salario' then c.de end,
                              'para', case when p_valores or c.campo <> 'salario' then c.para end, 'obs', c.obs)
      from fechamento_folha.correcoes c
      join (values ('cargo', 'Cargo'), ('unidade', 'Unidade'), ('depto', 'Departamento'), ('cc', 'Centro de custo'), ('salario', 'Salário'), ('vt', 'Vale-transporte'), ('outro', 'Outro recado')) k(campo, nome) on k.campo = c.campo
      cross join lateral (select case c.campo when 'salario' then fechamento_folha.reais(c.de::numeric, p_valores) else c.de end as de,
                                 case c.campo when 'salario' then fechamento_folha.reais(c.para::numeric, p_valores) else c.para end as para) v
     where c.competencia = p_competencia
    union all
    select a.matricula, a.envio, a.texto,
           coalesce(nullif(concat_ws(' - ', case when a.assistencial then 'Contribuição assistencial' end, case when a.vale_refeicao then 'Vale-refeição (1%)' end, case when a.vale_transporte then 'Vale-transporte (6%)' end), ''), 'Sem descontos'),
           jsonb_build_object('origem', 'admissao', 'aba', 'Admissões', 'nome', 'Admissão', 'assistencial', a.assistencial, 'vale_refeicao', a.vale_refeicao, 'vale_transporte', a.vale_transporte)
      from (select coalesce(d.matricula, e.matricula) as matricula, d.envio, d.texto, coalesce(d.assistencial, true) as assistencial, coalesce(d.vale_refeicao, true) as vale_refeicao,
                   coalesce(d.vale_transporte, true) as vale_transporte, e.matricula is not null as entrou
              from (select distinct x.matricula from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where x.admissao between mes.inicio and mes.fim) e
              full join (select x.* from fechamento_folha.admissao_descontos x where x.competencia = p_competencia) d on d.matricula = e.matricula) a
     where a.entrou or a.envio is not null
    union all
    select q.matricula, q.envio, q.texto, 'Alterar valor de premiação para ' || fechamento_folha.reais(q.valor, p_valores),
           jsonb_build_object('origem', 'premio', 'aba', 'Lançamentos', 'nome', 'Premiação alterada', 'valor', case when p_valores then q.valor end)
      from (select x.matricula, x.envio, x.texto, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia and x.texto is not null
            union all                                 -- só depois do primeiro envio com a Premiação concluída: o que a contabilidade tem contra a conta de agora
            select coalesce(a.matricula, b.matricula), null, null, coalesce(b.valor, 0)
              from (select distinct on (x.matricula) x.matricula, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia order by x.matricula, x.envio desc) a
              full join (select x.matricula, sum(x.premio) as valor from mes cross join lateral fechamento_folha.premio_pessoa(mes.competencia) x
                          where exists (select 1 from fechamento_folha.premio_enviado y where y.competencia = mes.competencia) group by x.matricula) b on b.matricula = a.matricula
             where coalesce(a.valor, 0) <> coalesce(b.valor, 0)) q
  )
  select r.matricula, r.envio, r.item || jsonb_build_object('matricula', r.matricula, 'colaborador', btrim(p.nome), 'envio', r.envio, 'texto', case when p_valores then coalesce(r.enviado, r.texto) else r.texto end)
    from recado r
    join mes on r.envio is not null or not mes.fechada
    left join tata_plus.profiles p on p.matricula = r.matricula;
$$;

-- Situação das três etapas, do mês inteiro. falta: o que impede de concluir.
create or replace function fechamento_folha.situacao_etapas(p_competencia text)
returns table (etapa text, concluida boolean, resumo text, falta text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with loja as (
    select x.n, x.onde, count(g.data) as dias, max(c.fim - c.inicio + 1) as periodo,
           concat_ws(' e ', case when count(f.retencao_pct) = 0 then 'a retenção' end, case when count(g.data) = 0 then 'a gorjeta dos dias' end) as falta
      from (values (1, 'Itaim', 'no Itaim'), (2, 'Pinheiros', 'em Pinheiros')) x(n, unidade, onde)
      join fechamento_folha.competencias c on c.competencia = p_competencia
      left join fechamento_folha.gorjeta_dia g on g.unidade = x.unidade and g.data between c.inicio and c.fim
      left join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = x.unidade
     group by x.n, x.onde
  ),
  conta as (
    select 'gorjeta' as etapa, string_agg(l.dias || ' de ' || l.periodo || ' dias ' || l.onde, ' e ' order by l.n) as resumo,
           string_agg('Falta informar ' || l.falta || ' ' || l.onde || '.', ' ' order by l.n) filter (where l.falta <> '') as falta from loja l
    union all
    select 'premiacao', count(distinct p.matricula) || case when count(distinct p.matricula) = 1 then ' pessoa' else ' pessoas' end || ' com prêmio',
           'Falta apurar o prêmio de ' || nullif(count(distinct p.matricula) filter (where p.falta_apurar), 0) || case when count(distinct p.matricula) filter (where p.falta_apurar) = 1 then ' pessoa.' else ' pessoas.' end
      from fechamento_folha.premio_pessoa(p_competencia) p
    union all
    select 'lancamentos', count(*) || case when count(*) = 1 then ' lançamento' else ' lançamentos' end || coalesce(', ' || nullif(count(*) filter (where i.envio is null), 0) || ' a enviar', ''), null
      from fechamento_folha.itens_mes(p_competencia, false) i
  )
  select c.etapa, coalesce(e.concluida, false), c.resumo, c.falta
    from conta c left join fechamento_folha.etapas e on e.competencia = p_competencia and e.etapa = c.etapa;
$$;

-- ───────────── 6) Leitura da página ─────────────
create or replace function tata_plus.folha_fechamento(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub   text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  if p_competencia < '2027-01' then raise exception 'Lançamentos e Fechamento começam em janeiro de 2027.'; end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;

  return (
    with gente as materialized (select * from fechamento_folha.pagamento_pessoa(c.competencia) p where v_todas or p.matricula = any(v_sub)),
    banco as materialized (select * from fechamento_folha.banco_horas_mes(c.competencia))
    select jsonb_build_object(
      'competencia', c.competencia, 've_valores', v_valor,
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'enviar', not c.fechada and v_todas and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::exportar-csv'), false),
      'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
                  from fechamento_folha.competencias k where k.competencia >= '2027-01'),
      'etapas', (select jsonb_agg(to_jsonb(s) order by array_position(array['gorjeta', 'premiacao', 'lancamentos'], s.etapa)) from fechamento_folha.situacao_etapas(c.competencia) s),
      'tipos', (select jsonb_agg(jsonb_build_object('id', t.id, 'nome', t.nome, 'sentido', t.sentido, 'em_horas', t.em_horas) order by t.ordem) from fechamento_folha.lancamento_tipos t where t.ativo),
      'envios', (select coalesce(jsonb_agg(jsonb_build_object('numero', e.numero, 'enviado_em', (e.atualizado_em at time zone 'America/Sao_Paulo')::date) order by e.numero), '[]')
                   from fechamento_folha.envios e where e.competencia = c.competencia),
      'pessoas', (select coalesce(jsonb_agg(to_jsonb(g) || jsonb_build_object('saldo_minutos', greatest(0, b.saldo - b.pagar), 'horas_mes', b.horas_mes, 'valor_hora', b.valor_hora, 'conferencia', 'pendente')
                          || case when v_valor then '{}' else jsonb_build_object('valor_hora', null, 'salario', null, 'fixo', null, 'gorjeta', null, 'premio', null, 'extras', null, 'descontos', null, 'adiantamentos', null, 'total', null,
                           'partes', (select jsonb_agg(x || '{"gorjeta": null, "premio": null, "valor_ponto": null, "premio_descontos": null, "premio_bonus": null}' order by n) from jsonb_array_elements(g.partes) with ordinality k(x, n))) end
                         order by g.nome, g.matricula), '[]')
                    from gente g join banco b on b.matricula = g.matricula),   -- saldo_minutos: o que ainda dá para lançar
      -- primeiro o que falta enviar
      'itens', (select coalesce(jsonb_agg(i.item order by coalesce(i.envio, 0), i.item ->> 'aba', i.item ->> 'colaborador', i.matricula, i.item ->> 'origem', (i.item ->> 'id')::bigint), '[]')
                  from fechamento_folha.itens_mes(c.competencia, v_valor) i where v_todas or i.matricula = any(v_sub)),
      'historico', (select coalesce(jsonb_agg(jsonb_build_object('competencia', h.competencia, 'unidade', h.unidade, 'departamento', h.departamento, 'total', case when v_valor then h.total end) order by h.competencia, h.unidade, h.departamento), '[]')
                      from (select c.competencia, g.unidade, g.departamento, sum(g.total) as total from gente g group by g.unidade, g.departamento
                            union all
                            select k.competencia, p.unidade, p.departamento, sum(p.total) from fechamento_folha.competencias k cross join lateral fechamento_folha.pagamento_pessoa(k.competencia) p
                             where k.competencia >= '2027-01' and k.competencia <> c.competencia and (v_todas or p.matricula = any(v_sub)) group by k.competencia, p.unidade, p.departamento) h),
      'pendencias', (select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'unidade', g.unidade, 'nome', g.nome, 'texto', x.texto) order by x.tipo, g.nome), '[]')
                       from gente g join banco b on b.matricula = g.matricula
                       cross join lateral (values
                         (coalesce(g.salario, 0) = 0, 'Sem salário', 'O cargo ' || coalesce(g.cargo, '(vazio)') || ', em ' || coalesce(g.departamento, '(vazio)') || ', está sem salário em Cargos e Salários. Até lá, o fixo sai zero e não dá para pagar banco de horas.'),
                         (b.pagar > b.saldo, 'Banco de horas', case when b.demissao is null then 'Tem ' || fechamento_folha.horas(b.pagar) || ' a pagar, e o saldo caiu para ' || fechamento_folha.horas(b.saldo) || '. Mude em Prêmio + Gorjeta antes de gerar o arquivo.'
                            else 'Saiu em ' || to_char(b.demissao, 'DD/MM/YYYY') || ' e tem ' || fechamento_folha.horas(b.pagar) || ' a pagar. O saldo é pago na rescisão: exclua o lançamento.' end)) x(vale, tipo, texto)
                      where x.vale and not c.fechada)));
end $$;

-- ───────────── 7) Gravações ─────────────
-- Lançar para alguém: a pessoa é da equipe de quem lança e está no mês. Segura a base dela até o fim, para dois lançamentos ao mesmo tempo
-- não passarem do saldo nem repetirem a correção.
create or replace function fechamento_folha.exigir_pessoa(p_competencia text, p_matricula text)
returns void
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if (dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) or p_matricula = any(tata_plus.minha_subarvore())) is not true then
    raise exception 'Esta pessoa não é da sua equipe.' using errcode = '42501';
  end if;
  perform 1 from fechamento_folha.pessoa_mes b where b.competencia = p_competencia and b.matricula = p_matricula for update;
  if not found then raise exception 'Esta pessoa não está neste mês.'; end if;
end $$;

-- Um lançamento em horas. O limite é o saldo sem o que já está escolhido; para a contabilidade vão só as horas.
create or replace function fechamento_folha.lancar_horas(p_competencia text, p_matricula text, p_tipo text, p_minutos integer, p_obs text)
returns void
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare b record; v_valor numeric;
begin
  if (p_minutos > 0) is not true then raise exception 'Informe as horas (00:00).'; end if;
  select x.nome, x.salario, x.horas_mes, x.demissao, greatest(0, x.saldo - x.pagar) as livre into b from fechamento_folha.banco_horas_mes(p_competencia, p_matricula) x;
  if b.demissao is not null then raise exception '% saiu no período: o banco de horas é pago na rescisão.', b.nome; end if;
  if p_minutos > b.livre then raise exception 'Maior que o saldo de %, que é de %.', b.nome, fechamento_folha.horas(b.livre); end if;
  if b.salario > 0 and b.horas_mes is null then raise exception 'Falta a jornada de % no RHID: sem ela, não dá para calcular o valor da hora.', b.nome; end if;
  v_valor := fechamento_folha.valor_horas(b.salario, b.horas_mes, p_minutos);
  if (v_valor > 0) is not true then raise exception 'O cargo de % está sem salário em Cargos e Salários.', b.nome; end if;
  insert into fechamento_folha.lancamentos (competencia, matricula, tipo_id, minutos, horas_mes, valor, obs) values (p_competencia, p_matricula, p_tipo, p_minutos, b.horas_mes, v_valor, p_obs);
end $$;

-- As horas a pagar, da coluna BCH de Prêmio + Gorjeta. Troca o que estava escolhido e não enviado; 0 retira. Grava todos ou nenhum.
create or replace function tata_plus.folha_banco_horas_salvar(p_competencia text, p_itens jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare i record;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento') is not true then
    raise exception 'Você não tem permissão para lançar.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'lancamentos');
  if jsonb_typeof(p_itens) is distinct from 'array' or p_itens = '[]' then raise exception 'Informe as horas (00:00).'; end if;
  if (select count(*) > count(distinct coalesce(x ->> 'matricula', '')) from jsonb_array_elements(p_itens) x) then raise exception 'A mesma pessoa veio duas vezes.'; end if;

  for i in select x.matricula, x.minutos from jsonb_to_recordset(p_itens) x(matricula text, minutos integer) order by x.matricula loop   -- sempre na mesma ordem: duas gravações juntas não se travam
    perform fechamento_folha.exigir_pessoa(p_competencia, i.matricula);
    if (i.minutos >= 0) is not true then raise exception 'Informe as horas (00:00).'; end if;
    delete from fechamento_folha.lancamentos l where l.competencia = p_competencia and l.matricula = i.matricula and l.tipo_id = 'banco' and l.envio is null;
    if i.minutos > 0 then perform fechamento_folha.lancar_horas(p_competencia, i.matricula, 'banco', i.minutos, null); end if;
  end loop;
  return jsonb_build_object('ok', true);
exception when data_exception then raise exception 'Informe as horas (00:00).';
end $$;

create or replace function tata_plus.folha_lancamento_salvar(p_competencia text, p_matricula text, p_tipo text, p_valor numeric, p_minutos integer, p_obs text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_valor numeric; t fechamento_folha.lancamento_tipos%rowtype;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento') is not true then
    raise exception 'Você não tem permissão para lançar.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'lancamentos');
  perform fechamento_folha.exigir_pessoa(p_competencia, p_matricula);
  select * into t from fechamento_folha.lancamento_tipos x where x.id = p_tipo and x.ativo;
  if not found then raise exception 'Escolha o que lançar.'; end if;

  if t.em_horas then
    perform fechamento_folha.lancar_horas(p_competencia, p_matricula, t.id, p_minutos, nullif(btrim(p_obs), ''));
  else
    v_valor := round(p_valor, 2);
    if (v_valor between 0.01 and 999999999) is not true then raise exception 'Informe o valor.'; end if;
    insert into fechamento_folha.lancamentos (competencia, matricula, tipo_id, valor, obs) values (p_competencia, p_matricula, t.id, v_valor, nullif(btrim(p_obs), ''));
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function tata_plus.folha_correcao_salvar(p_competencia text, p_matricula text, p_campo text, p_para text, p_obs text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_de text; v_para text := nullif(btrim(p_para), ''); v_obs text := nullif(btrim(p_obs), '');
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento') is not true then
    raise exception 'Você não tem permissão para lançar.' using errcode = '42501';
  end if;
  if p_campo = 'salario' and tata_plus.pode_ver_valores('folha') is not true then   -- sem ver o salário, corrigiria às cegas
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'lancamentos');
  perform fechamento_folha.exigir_pessoa(p_competencia, p_matricula);

  if p_campo = 'outro' then
    if v_obs is null then raise exception 'Escreva o recado.'; end if;
    v_para := null;
  else
    if exists (select 1 from fechamento_folha.correcoes c where c.competencia = p_competencia and c.matricula = p_matricula and c.campo = p_campo and c.envio is null) then
      raise exception 'Já existe uma correção deste campo a enviar para esta pessoa. Exclua a anterior.';
    end if;
    if v_para is null then raise exception 'Informe o novo valor.'; end if;
    if p_campo = 'vt' and v_para not in ('Não descontar', 'Descontar') then raise exception 'Escolha se o vale-transporte é descontado ou não.'; end if;
    if p_campo = 'salario' then
      v_para := round(v_para::numeric, 2);
      if v_para::numeric not between 0.01 and 999999999 then raise exception 'Informe o novo salário.'; end if;
    end if;
    -- o valor de hoje é o da última correção do mês ou, sem ela, o da base
    select c.para into v_de from fechamento_folha.correcoes c where c.competencia = p_competencia and c.matricula = p_matricula and c.campo = p_campo order by c.id desc limit 1;
    if not found then
      select case p_campo when 'cargo' then e.cargo when 'unidade' then e.unidade when 'depto' then e.departamento when 'cc' then e.departamento when 'salario' then round(e.salario, 2)::text end into v_de
        from fechamento_folha.equipe_mes(p_competencia) e where e.matricula = p_matricula order by e.inicio desc limit 1;
    end if;
    if v_para = v_de then raise exception 'É igual ao atual.'; end if;
    if p_campo = 'vt' then v_de := null; end if;      -- o recado do vale-transporte não tem "de"
  end if;
  insert into fechamento_folha.correcoes (competencia, matricula, campo, de, para, obs) values (p_competencia, p_matricula, p_campo, v_de, v_para, v_obs);
  return jsonb_build_object('ok', true);
exception when data_exception then raise exception 'Valor inválido.';
          when check_violation or not_null_violation then raise exception 'Escolha o que corrigir.';
end $$;

create or replace function tata_plus.folha_admissao_salvar(p_competencia text, p_matricula text, p_assistencial boolean, p_vale_refeicao boolean, p_vale_transporte boolean)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento') is not true then
    raise exception 'Você não tem permissão para lançar.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'lancamentos');
  perform fechamento_folha.exigir_pessoa(p_competencia, p_matricula);
  if not exists (select 1 from tata_plus.profiles p join fechamento_folha.competencias c on c.competencia = p_competencia where p.matricula = p_matricula and p.data_admissao between c.inicio and c.fim) then
    raise exception 'Esta pessoa não foi admitida neste mês.';
  end if;
  insert into fechamento_folha.admissao_descontos (competencia, matricula, assistencial, vale_refeicao, vale_transporte)
  values (p_competencia, p_matricula, coalesce(p_assistencial, true), coalesce(p_vale_refeicao, true), coalesce(p_vale_transporte, true))
  on conflict (competencia, matricula) do update set assistencial = excluded.assistencial, vale_refeicao = excluded.vale_refeicao, vale_transporte = excluded.vale_transporte;
  return jsonb_build_object('ok', true);
end $$;

-- As duas exclusões. Item já enviado é recusado pela trava da tabela.
create or replace function fechamento_folha.excluir_item(p_origem text, p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_mes text; v_quem text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::excluir-lancamento') is not true then
    raise exception 'Você não tem permissão para excluir.' using errcode = '42501';
  end if;
  select x.competencia, x.matricula into v_mes, v_quem
    from (select 'lancamento' as origem, l.id, l.competencia, l.matricula from fechamento_folha.lancamentos l union all select 'correcao', c.id, c.competencia, c.matricula from fechamento_folha.correcoes c) x
   where x.origem = p_origem and x.id = p_id;
  if not found then raise exception 'Este lançamento não existe mais. Atualize a página.'; end if;
  perform fechamento_folha.exigir_etapa_aberta(v_mes, 'lancamentos');
  perform fechamento_folha.exigir_pessoa(v_mes, v_quem);
  if p_origem = 'lancamento' then delete from fechamento_folha.lancamentos l where l.id = p_id; else delete from fechamento_folha.correcoes c where c.id = p_id; end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function tata_plus.folha_lancamento_excluir(p_id bigint)
returns jsonb language sql security definer set search_path to 'fechamento_folha', 'pg_temp'
as $$ select fechamento_folha.excluir_item('lancamento', p_id) $$;

create or replace function tata_plus.folha_correcao_excluir(p_id bigint)
returns jsonb language sql security definer set search_path to 'fechamento_folha', 'pg_temp'
as $$ select fechamento_folha.excluir_item('correcao', p_id) $$;

-- Tudo o que falta enviar, de todas as unidades: numera, grava o texto, marca e devolve. Vale com a etapa concluída, mas não com o mês fechado.
create or replace function tata_plus.folha_envio_gerar(p_competencia text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_fechada boolean; v_num integer; v_itens jsonb; v_premios jsonb; v_quem text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::exportar-csv') is not true then
    raise exception 'Você não tem permissão para gerar o arquivo.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then   -- o arquivo leva os valores
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) is not true then
    raise exception 'O arquivo leva todas as unidades: só o RH pode gerar.' using errcode = '42501';
  end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para enviar de janeiro de 2027 em diante.'; end if;
  select c.fechada into v_fechada from fechamento_folha.competencias c where c.competencia = p_competencia for update;   -- ninguém lança enquanto o arquivo é gerado
  if v_fechada is not false then raise exception 'Este mês está fechado ou ainda não começou.'; end if;

  -- o que foi enviado não volta: nada de horas acima do saldo nem de quem já saiu
  select string_agg(b.nome || case when b.demissao is null then '' else ' (desligamento)' end, ', ' order by b.nome) into v_quem from fechamento_folha.banco_horas_mes(p_competencia) b where b.pagar > b.saldo;
  if v_quem is not null then raise exception 'Banco de horas acima do saldo: %. Corrija antes de gerar o arquivo.', v_quem; end if;

  -- os recados e o prêmio de cada pessoa saem da mesma leitura
  select (select jsonb_agg(i.item order by i.item ->> 'aba', i.item ->> 'colaborador', i.matricula, i.item ->> 'origem', (i.item ->> 'id')::bigint) from fechamento_folha.itens_mes(p_competencia, true) i where i.envio is null),
         (select jsonb_object_agg(q.matricula, q.valor) from (select p.matricula, sum(p.premio) as valor from fechamento_folha.premio_pessoa(p_competencia) p group by p.matricula) q)
    into v_itens, v_premios;
  if v_itens is null then raise exception 'Não há nada a enviar.'; end if;
  insert into fechamento_folha.envios (competencia, numero)
  select p_competencia, coalesce(max(e.numero), 0) + 1 from fechamento_folha.envios e where e.competencia = p_competencia returning numero into v_num;

  update fechamento_folha.lancamentos l set envio = v_num, texto = i.texto, valor = i.valor, horas_mes = i.horas_mes
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text, valor numeric, horas_mes integer) where i.origem = 'lancamento' and l.id = i.id;
  update fechamento_folha.correcoes c set envio = v_num, texto = i.texto
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text) where i.origem = 'correcao' and c.id = i.id;
  insert into fechamento_folha.admissao_descontos (competencia, matricula, assistencial, vale_refeicao, vale_transporte, envio, texto)
  select p_competencia, i.matricula, i.assistencial, i.vale_refeicao, i.vale_transporte, v_num, i.texto
    from jsonb_to_recordset(v_itens) i(origem text, matricula text, assistencial boolean, vale_refeicao boolean, vale_transporte boolean, texto text) where i.origem = 'admissao'
  on conflict (competencia, matricula) do update set envio = excluded.envio, texto = excluded.texto;

  -- o prêmio de todos, a partir do primeiro envio com a Premiação concluída: é com ele que a próxima mudança é comparada
  if exists (select 1 from fechamento_folha.premio_enviado x where x.competencia = p_competencia)
     or exists (select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'premiacao' and e.concluida) then
    insert into fechamento_folha.premio_enviado (competencia, matricula, envio, valor, texto)
    select p_competencia, coalesce(i.matricula, p.key), v_num, coalesce(i.valor, p.value::numeric), i.texto
      from jsonb_each_text(coalesce(v_premios, '{}')) p
      full join (select x.* from jsonb_to_recordset(v_itens) x(origem text, matricula text, valor numeric, texto text) where x.origem = 'premio') i on i.matricula = p.key;
  end if;
  return jsonb_build_object('numero', v_num, 'itens', (select jsonb_agg(x || jsonb_build_object('envio', v_num) order by n) from jsonb_array_elements(v_itens) with ordinality k(x, n)));
end $$;

-- ───────────── 8) Acesso ─────────────
revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all sequences in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;
do $$
declare v_f text;
begin
  for v_f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'tata_plus'::regnamespace
              and p.proname in ('folha_fechamento', 'folha_banco_horas_salvar', 'folha_lancamento_salvar', 'folha_lancamento_excluir', 'folha_correcao_salvar', 'folha_correcao_excluir', 'folha_admissao_salvar', 'folha_envio_gerar') loop
    execute format('revoke all on function %s from public, anon', v_f);
    execute format('grant execute on function %s to authenticated', v_f);
  end loop;
end $$;

-- ───────────── 9) Conferência ─────────────
-- Se algo não bater, nada desta migration fica.
do $$
declare v_lido jsonb; v_bh jsonb; v_n integer;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if exists (select 1 from folha_antes a where a.premiacao is distinct from tata_plus.folha_premiacao() or a.variavel is distinct from tata_plus.folha_premio_gorjeta(null, 1000) - 'banco_horas'
                or a.dezembro is distinct from tata_plus.folha_gorjeta('2026-12') or a.janeiro is distinct from tata_plus.folha_gorjeta('2027-01')) then
    raise exception 'As abas Gorjeta, Premiação ou Prêmio + Gorjeta mudaram.';
  end if;

  v_lido := tata_plus.folha_fechamento('2027-01');
  create temp table folha_gente as
    select g.* from jsonb_to_recordset(v_lido -> 'pessoas') as g(matricula text, dias integer, dias_periodo integer, salario numeric, fixo numeric, gorjeta numeric, premio numeric, extras numeric, descontos numeric, adiantamentos numeric, total numeric, partes jsonb);
  select count(*) into v_n from (select distinct b.matricula from fechamento_folha.pessoa_mes b where b.competencia = '2027-01') b full join folha_gente g using (matricula) where b.matricula is null or g.matricula is null;
  if v_n > 0 or (select count(*) <> count(distinct g.matricula) from folha_gente g) then raise exception 'As pessoas do Fechamento não são as da base do mês.'; end if;
  select count(*) into v_n
    from (select l.matricula, sum(l.gorjeta) as gorjeta, sum(l.premio) as premio from jsonb_to_recordset(tata_plus.folha_premio_gorjeta('2027-01', 1) -> 'linhas') as l(matricula text, gorjeta numeric, premio numeric) group by l.matricula) v
    full join folha_gente g using (matricula) where coalesce(v.gorjeta, 0) <> coalesce(g.gorjeta, 0) or coalesce(v.premio, 0) <> coalesce(g.premio, 0);
  if v_n > 0 then raise exception 'Gorjeta ou prêmio de % pessoa(s) não é o mesmo nas duas abas.', v_n; end if;
  select count(*) into v_n from folha_gente g join (select e.matricula, count(*) as linhas from fechamento_folha.equipe_mes('2027-01') e group by e.matricula) b using (matricula)
   where g.total is distinct from g.fixo + g.gorjeta + g.premio + g.extras - g.descontos - g.adiantamentos or (g.dias between 1 and g.dias_periodo) is not true
      or (g.dias = g.dias_periodo and b.linhas = 1 and g.fixo <> round(coalesce(g.salario, 0), 2));
  if v_n > 0 then raise exception 'O total de % pessoa(s) não fecha.', v_n; end if;
  if (select sum((h ->> 'total')::numeric) from jsonb_array_elements(v_lido -> 'historico') h where h ->> 'competencia' = '2027-01') is distinct from (select sum(g.total) from folha_gente g) then
    raise exception 'O histórico não soma o total do mês.';
  end if;
  select count(distinct b.matricula) into v_n from fechamento_folha.pessoa_mes b join tata_plus.profiles p on p.matricula = b.matricula where b.competencia = '2027-01' and p.data_admissao between '2026-12-16' and '2027-01-15';
  if jsonb_array_length(v_lido -> 'itens') <> v_n or jsonb_array_length(v_lido -> 'tipos') <> 10 or jsonb_array_length(v_lido -> 'etapas') <> 3 then
    raise exception 'Recados, tipos ou etapas não batem.';
  end if;

  -- banco de horas: sem nada lançado, o saldo é o do RHID no último dia; negativo e quem já saiu ficam de fora
  v_bh := tata_plus.folha_premio_gorjeta('2027-01', 1) -> 'banco_horas';
  select count(*) into v_n
    from (select distinct on (d.matricula) d.matricula, d.bh_final_min as saldo from dp_rh.ponto_dia d join fechamento_folha.pessoa_mes m on m.matricula = d.matricula and m.competencia = '2027-01' where d.data <= '2027-01-15' order by d.matricula, d.data desc) r
    join tata_plus.profiles p on p.matricula = r.matricula and not (p.status = 'Inativo' and coalesce(p.data_demissao <= '2027-01-15', false)) and r.saldo > 0
    full join jsonb_to_recordset(v_bh -> 'pessoas') as b(matricula text, saldo integer, pagar integer, enviado integer) on b.matricula = r.matricula
   where r.saldo is distinct from b.saldo or b.pagar + b.enviado <> 0;
  if v_n > 0 then raise exception 'O saldo do banco de horas de % pessoa(s) não é o do RHID.', v_n; end if;
  if (v_bh ->> 'saldo_em')::date is distinct from (select least('2027-01-15', max(d.data)) from dp_rh.ponto_dia d) or tata_plus.folha_premio_gorjeta('2026-12', 1) -> 'banco_horas' <> 'null' then
    raise exception 'Banco de horas com o dia ou o mês errado.';
  end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'tata_plus'::regnamespace and p.proname like 'folha%' and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute')))
     or exists (select 1 from pg_proc p where p.pronamespace = 'fechamento_folha'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute'))
     or exists (select 1 from pg_class t where t.relnamespace = 'fechamento_folha'::regnamespace and t.relkind = 'r' and (not t.relrowsecurity or has_table_privilege('authenticated', t.oid, 'select'))) then
    raise exception 'Acesso errado nas funções ou nas tabelas.';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes, folha_gente;
