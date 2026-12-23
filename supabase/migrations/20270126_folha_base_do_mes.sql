-- Folha de Pagamento › base do mês e gorjeta do mês aberto, calculada pelo cadastro (de dezembro/2026 em diante).
-- Roteiro: git-claude/folha-base-de-dados.md. Nenhum dado de pessoa e nenhum valor neste arquivo: tudo é lido no banco.
--
-- 1) faturamento_mes.provisao    — a coluna já existia no banco (criada direto, em 23/12/2026); aqui fica registrada e passa a
--                                  aceitar desconto. É o adiantamento de gorjeta da mudança de período: positivo no mês em que
--                                  foi pago, negativo nos meses em que é descontado.
-- 2) fechamento_folha.lotacoes   — em que unidade e departamento cada pessoa esteve e desde quando. O cadastro (RHID → profiles)
--                                  só guarda a situação de hoje; aqui a linha anterior fica, e é ela que diz de onde a pessoa veio.
-- 3) fechamento_folha.pessoa_mes — a base do mês: quem trabalhou, em que unidade e em que dias, com o cargo do cadastro e os
--                                  pontos e o salário de Cargos e Salários (dp_rh.cargos).
-- 4) rotina_diaria()             — todo dia às 8h40, depois do RHID (8h): abre o mês que começou, guarda as trocas e atualiza a
--                                  base dos meses abertos. Mês fechado não muda.
-- 5) apuracao()                  — com quantos pontos cada pessoa entrou na divisão de cada dia, e por quê. É a única conta de
--                                  presença: a leitura da página e, depois, o fechamento usam esta.
-- 6) folha_gorjeta()             — passa a mostrar também o mês aberto. Mês importado sai igual a antes.
-- 7) folha_presenca_salvar()     — ajuste manual de um dia.

-- Guarda a leitura dos meses importados para comparar no fim: eles não podem mudar.
do $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select c.competencia, tata_plus.folha_gorjeta(c.competencia) as lido
      from fechamento_folha.competencias c
     where exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────── 1) Provisão ─────────────
alter table fechamento_folha.faturamento_mes add column if not exists provisao numeric;
alter table fechamento_folha.faturamento_mes drop constraint if exists faturamento_mes_provisao;
alter table fechamento_folha.faturamento_mes add constraint faturamento_mes_provisao check (provisao is null or unidade in ('Itaim', 'Pinheiros'));
comment on column fechamento_folha.faturamento_mes.provisao is
  'Adiantamento de gorjeta (positivo) ou desconto do que foi adiantado (negativo), antes da retenção. Não faz parte de nenhum dia: é dividido pelos pontos de quem estava na divisão no último dia do período.';

-- ───────────── 2) Tabelas ─────────────
create table if not exists fechamento_folha.lotacoes (
  matricula      text not null,
  desde          date not null,                       -- vale até a linha seguinte da mesma pessoa
  unidade        text not null,
  departamento   text,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (matricula, desde)
);

create table if not exists fechamento_folha.pessoa_mes (
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,
  inicio         date not null,                       -- primeiro e último dia da pessoa nesta unidade, dentro do período
  fim            date not null,
  unidade        text not null,
  departamento   text,
  cargo          text,
  cargo_id       text,                                -- código em dp_rh.cargos; nulo = o cargo não existe lá
  ponto_gorjeta  numeric,                             -- nulo = vazio em Cargos e Salários: não reparte gorjeta
  ponto_premio   numeric,
  salario_fixo   numeric(14,2),
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, inicio),       -- quem troca de unidade no mês tem uma linha por unidade
  constraint pessoa_mes_periodo check (inicio <= fim)
);

alter table fechamento_folha.lotacoes   enable row level security;
alter table fechamento_folha.pessoa_mes enable row level security;

create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.pessoa_mes
  for each row execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.pessoa_mes
  for each statement execute function fechamento_folha.travar_mes_fechado();

create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.pessoa_mes
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.pessoa_mes
  for each row execute function registro.registrar_movimentacao('competencia', 'matricula', 'inicio');
create or replace trigger registrar_truncate after truncate on fechamento_folha.pessoa_mes
  for each statement execute function registro.registrar_truncate();

create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.lotacoes
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.lotacoes
  for each row execute function registro.registrar_movimentacao('matricula', 'desde');
create or replace trigger registrar_truncate after truncate on fechamento_folha.lotacoes
  for each statement execute function registro.registrar_truncate();

-- ───────────── 3) Nomes iguais nos dois cadastros ─────────────
-- O RHID chama de "Tatá House" o que a Folha e Cargos e Salários chamam de "Tatá House Itaim".
create or replace function fechamento_folha.unidade_padrao(p_unidade text)
returns text
language sql
immutable
set search_path to 'pg_catalog'
as $$
  select case btrim(p_unidade) when 'Tatá House' then 'Tatá House Itaim' else nullif(btrim(p_unidade), '') end;
$$;

-- Texto sem diferença de maiúscula, acento e espaço: o RHID traz "Garçom Jr" e Cargos e Salários guarda "Garçom JR".
create or replace function fechamento_folha.chave_cargo(p_texto text)
returns text
language sql
stable
set search_path to 'public'
as $$
  select regexp_replace(lower(public.unaccent(btrim(p_texto))), '\s+', ' ', 'g');
$$;

-- ───────────── 4) Histórico de unidade ─────────────
-- Compara o cadastro com a última linha de cada pessoa e, se mudou, guarda a situação nova. A data é a do dia em que a mudança
-- chegou do RHID (tata_plus.colaborador_lotacao). Duas mudanças no mesmo dia: fica a última.
create or replace function fechamento_folha.atualizar_lotacoes()
returns integer
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_n integer;
begin
  insert into fechamento_folha.lotacoes (matricula, desde, unidade, departamento)
  select p.matricula, greatest(coalesce(l.desde, p.data_admissao), u.desde), fechamento_folha.unidade_padrao(p.unidade), p.departamento
    from tata_plus.profiles p
    left join tata_plus.colaborador_lotacao l on l.matricula = p.matricula
    left join lateral (select x.* from fechamento_folha.lotacoes x
                        where x.matricula = p.matricula order by x.desde desc limit 1) u on true
   where p.data_admissao is not null
     and fechamento_folha.unidade_padrao(p.unidade) is not null
     and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= '2026-11-16'))   -- quem saiu antes não entra em nenhuma base
     and (u.matricula is null
          or (u.unidade, u.departamento) is distinct from (fechamento_folha.unidade_padrao(p.unidade), p.departamento))
  on conflict (matricula, desde) do update set unidade = excluded.unidade, departamento = excluded.departamento;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ───────────── 5) Base do mês ─────────────
-- Calcula como a base deve estar e grava só a diferença. Admissão, demissão e troca de unidade entram no meio do mês. Cargo,
-- departamento, pontos e salário já gravados não mudam no meio do mês; o que estava vazio é preenchido quando aparecer.
-- Para ler alguém de novo em Cargos e Salários (correção): apagar as linhas da pessoa no mês e rodar esta função.
create or replace function fechamento_folha.montar_base(p_competencia text)
returns integer
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_ini date; v_fim date; v_n integer;
begin
  if not fechamento_folha.competencia_aberta(p_competencia) then
    raise exception 'O mês % está fechado ou não existe.', p_competencia;
  end if;
  select c.inicio, c.fim into v_ini, v_fim from fechamento_folha.competencias c where c.competencia = p_competencia;

  with gente as (                                     -- quem trabalhou no período, com a entrada e a saída dentro dele
    select p.matricula, p.cargo, greatest(v_ini, p.data_admissao) as ini,
           least(v_fim, case when p.status = 'Inativo' then p.data_demissao end) as fim
      from tata_plus.profiles p
     where p.data_admissao <= v_fim
       and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= greatest(v_ini, p.data_admissao)))
  ),
  linha as (                                          -- a primeira linha de cada pessoa vale desde sempre
    select l.matricula, l.unidade, l.departamento, lag(l.unidade) over w as antes,
           case when row_number() over w = 1 then '-infinity'::date else l.desde end as de
      from fechamento_folha.lotacoes l
    window w as (partition by l.matricula order by l.desde)
  ),
  trecho as (                                         -- um trecho por unidade, até a troca seguinte
    select n.matricula, n.unidade, n.de,
           coalesce(lead(n.de) over (partition by n.matricula order by n.de) - 1, 'infinity'::date) as ate
      from linha n
     where n.antes is distinct from n.unidade
  ),
  tabela as (
    select distinct on (fechamento_folha.chave_cargo(k.cargo_id)) fechamento_folha.chave_cargo(k.cargo_id) as chave,
           k.cargo_id, k.ponto_gorjeta, k.ponto_premio, k.salario_fixo
      from dp_rh.cargos k
     order by 1, k.cargo_id
  ),
  gravado as (                                        -- o que o mês já guardou da pessoa naquela unidade: os pontos são de cada unidade
    select distinct on (b.matricula, b.unidade) b.*
      from fechamento_folha.pessoa_mes b
     where b.competencia = p_competencia and b.cargo_id is not null
     order by b.matricula, b.unidade, b.inicio
  ),
  alvo as materialized (
    select g.matricula, greatest(g.ini, t.de) as inicio, least(g.fim, t.ate) as fim, t.unidade,
           coalesce(m.departamento, d.departamento)   as departamento,
           coalesce(m.cargo, g.cargo)                 as cargo,
           coalesce(m.cargo_id, k.cargo_id)           as cargo_id,
           coalesce(m.ponto_gorjeta, k.ponto_gorjeta) as ponto_gorjeta,
           coalesce(m.ponto_premio, k.ponto_premio)   as ponto_premio,
           coalesce(m.salario_fixo, k.salario_fixo)   as salario_fixo
      from gente g
      join trecho t on t.matricula = g.matricula and t.de <= g.fim and t.ate >= g.ini
      left join lateral (select n.departamento from linha n
                          where n.matricula = g.matricula and n.de <= least(g.fim, t.ate) order by n.de desc limit 1) d on true
      left join gravado m on m.matricula = g.matricula and m.unidade = t.unidade
      left join tabela k on k.chave = fechamento_folha.chave_cargo(coalesce(m.cargo_id, g.cargo || '-' || d.departamento || '-' || t.unidade))
  ),
  sai as (                                            -- desligado ainda sem data no cadastro continua na base até a data chegar
    delete from fechamento_folha.pessoa_mes b
     using tata_plus.profiles p
     where b.competencia = p_competencia and p.matricula = b.matricula
       and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= p.data_admissao))
       and not exists (select 1 from alvo a where a.matricula = b.matricula and a.inicio = b.inicio)
    returning 1
  ),
  muda as (
    update fechamento_folha.pessoa_mes b
       set fim = a.fim, unidade = a.unidade, departamento = a.departamento, cargo = a.cargo, cargo_id = a.cargo_id,
           ponto_gorjeta = a.ponto_gorjeta, ponto_premio = a.ponto_premio, salario_fixo = a.salario_fixo
      from alvo a
     where b.competencia = p_competencia and b.matricula = a.matricula and b.inicio = a.inicio
       and (b.fim, b.unidade, b.departamento, b.cargo, b.cargo_id, b.ponto_gorjeta, b.ponto_premio, b.salario_fixo)
           is distinct from (a.fim, a.unidade, a.departamento, a.cargo, a.cargo_id, a.ponto_gorjeta, a.ponto_premio, a.salario_fixo)
    returning 1
  ),
  entra as (
    insert into fechamento_folha.pessoa_mes
      (competencia, matricula, inicio, fim, unidade, departamento, cargo, cargo_id, ponto_gorjeta, ponto_premio, salario_fixo)
    select p_competencia, a.matricula, a.inicio, a.fim, a.unidade, a.departamento, a.cargo, a.cargo_id,
           a.ponto_gorjeta, a.ponto_premio, a.salario_fixo
      from alvo a
     where not exists (select 1 from fechamento_folha.pessoa_mes b
                        where b.competencia = p_competencia and b.matricula = a.matricula and b.inicio = a.inicio)
    returning 1
  )
  select (select count(*) from sai) + (select count(*) from muda) + (select count(*) from entra) into v_n;
  return v_n;
end $$;

-- ───────────── 6) Rotina diária ─────────────
create or replace function fechamento_folha.rotina_diaria(p_hoje date default (now() at time zone 'America/Sao_Paulo')::date)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_fim date; v_novo date; v_lotacoes integer; v_base jsonb := '{}'; r record;
begin
  loop                                                -- abre o mês que começou: do dia 16 ao dia 15
    select max(c.fim) into v_fim from fechamento_folha.competencias c;
    exit when v_fim is null or v_fim >= p_hoje;
    v_novo := (v_fim + interval '1 month')::date;
    insert into fechamento_folha.competencias (competencia, inicio, fim)
    values (to_char(v_novo, 'YYYY-MM'), v_fim + 1, v_novo);
    insert into fechamento_folha.etapas (competencia, etapa)
    select to_char(v_novo, 'YYYY-MM'), e from unnest(array['gorjeta', 'premiacao', 'lancamentos']) e;
  end loop;

  v_lotacoes := fechamento_folha.atualizar_lotacoes();

  for r in select c.competencia from fechamento_folha.competencias c
            where c.competencia >= '2026-12'          -- antes disso, a base é a da planilha (resultado_mes)
              and c.inicio <= p_hoje
              and fechamento_folha.competencia_aberta(c.competencia)
            order by c.inicio loop
    v_base := v_base || jsonb_build_object(r.competencia, fechamento_folha.montar_base(r.competencia));
  end loop;
  return jsonb_build_object('dia', p_hoje, 'lotacoes', v_lotacoes, 'base', v_base);
end $$;

-- ───────────── 7) Regras da presença ─────────────
-- Código do dia pelo texto do cadastro. Aceita o tipo do RHID ("Falta") e a resposta do líder ("realmente foi Falta",
-- "Não foi Falta, foi Folga Feriado"). Texto que não conhece devolve nulo e vira pendência.
create or replace function fechamento_folha.codigo_ausencia(p_texto text)
returns text
language sql
stable
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select case when t ~ '^falta'                                then 'F'
              when t ~ '^(suspensao de contrato|afastamento)' then 'AF'
              when t ~ '^suspensao'                            then 'S'
              when t ~ '^atestado'                             then 'A'
              when t ~ '^licenca'                              then 'L'
              when t ~ '^(folga|banco de horas|ferias)'        then 'FO'
              when t ~ '^trabalhou'                            then 'P' end
    from (select regexp_replace(fechamento_folha.chave_cargo(p_texto), '^(.* )?foi ', '')) x(t);
$$;

-- Quem continua na divisão da gorjeta: como o histórico foi pago e como está na planilha de dezembro/2026. Folga, férias, banco de
-- horas e licença (menos maternidade) continuam; falta, atestado, suspensão e afastamento saem. Licença marcada à mão, sem o tipo,
-- sai. Para mudar a regra, é só aqui.
create or replace function fechamento_folha.fica_na_divisao(p_codigo text, p_motivo text default null)
returns boolean
language sql
immutable
set search_path to 'pg_catalog'
as $$
  select p_codigo in ('P', 'FO') or (p_codigo = 'L' and coalesce(p_motivo !~* 'maternidade', false));
$$;

-- Pessoas do mês em Itaim e Pinheiros, uma linha por trecho. Cargo que não existia em Cargos e Salários quando a base foi montada
-- é procurado de novo na hora: assim que for cadastrado, a pessoa entra na divisão.
create or replace function fechamento_folha.equipe_gorjeta(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, pontos numeric,
               inicio date, fim date, admissao date, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo,
         coalesce(b.cargo_id, k.cargo_id) is not null, coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0),
         b.inicio, b.fim, p.data_admissao, case when p.status = 'Inativo' then p.data_demissao end
    from fechamento_folha.pessoa_mes b
    join tata_plus.profiles p on p.matricula = b.matricula
    left join lateral (select c.cargo_id, c.ponto_gorjeta from dp_rh.cargos c
                        where b.cargo_id is null
                          and fechamento_folha.chave_cargo(c.cargo_id) = fechamento_folha.chave_cargo(b.cargo || '-' || b.departamento || '-' || b.unidade)
                        order by c.cargo_id limit 1) k on true
   where b.competencia = p_competencia and b.unidade in ('Itaim', 'Pinheiros');
$$;

-- Uma linha por pessoa, unidade e dia do período. Mês importado (ou fechado): o que está gravado. Mês aberto, nesta ordem:
-- fora da empresa ou em outra unidade, ajuste manual, absenteísmo (valendo a resposta do líder), férias, escala, presente.
-- As sanções não entram na conta: guardam o dia da ocorrência, e o dia cumprido é o do absenteísmo.
create or replace function fechamento_folha.apuracao(p_competencia text)
returns table (matricula text, unidade text, data date, codigo text, pontos numeric, origem text, motivo text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  dias as (
    select d::date as data from mes cross join lateral generate_series(mes.inicio, mes.fim, interval '1 day') d
  ),
  equipe as (
    select e.* from fechamento_folha.equipe_gorjeta(p_competencia) e where e.pontos > 0
  ),
  grade as (
    select g.matricula, g.unidade, d.data, e.pontos,
           case when e.matricula is null then case when d.data < g.admissao then 'ADM' when d.data > g.demissao then 'DEM' else 'TRO' end end as fora
      from (select distinct x.matricula, x.unidade, x.admissao, x.demissao from equipe x) g
      cross join dias d
      left join equipe e on e.matricula = g.matricula and e.unidade = g.unidade and d.data between e.inicio and e.fim
  ),
  cadastro as (
    select distinct on (z.matricula, z.data) z.matricula, z.data, z.codigo, z.origem, z.motivo
      from (select a.matricula, a.data_falta as data, 1 as ordem, 'ausencias' as origem,
                   coalesce(fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)) as codigo,
                   regexp_replace(btrim(case when fechamento_folha.codigo_ausencia(a.devolutiva) is not null then a.devolutiva else a.tipo end), '^(.* )?foi ', '') as motivo
              from dp_rh.ausencias a join mes on a.data_falta between mes.inicio and mes.fim
             where not coalesce(a.excluido, false)
            union all
            select f.matricula, d.data, 2, 'ferias', 'FO', 'Férias'
              from dp_rh.ferias f
              cross join lateral (values (f.ini1, f.fim1), (f.ini2, f.fim2), (f.ini3, f.fim3)) v(ini, fim)
              join dias d on d.data between v.ini and v.fim
             where f.aprovado = 'Sim'
            union all
            select s.matricula, s.data, 3, 'escala', 'FO', coalesce(nullif(btrim(s.folga_tipo), ''), 'Folga')
              from dp_rh.escala_dias s join mes on s.data between mes.inicio and mes.fim
             where s.folga and s.folga_tipo is distinct from 'Curso') z
     where z.codigo is not null
     order by z.matricula, z.data, z.ordem
  )
  select r.matricula, r.unidade, d.data, coalesce(p.codigo, 'P'), coalesce(p.pontos, r.ponto_gorjeta), p.origem, null::text
    from mes
    join fechamento_folha.resultado_mes r on mes.gravado and r.competencia = p_competencia
    cross join dias d
    left join fechamento_folha.presenca_dia p on p.data = d.data and p.matricula = r.matricula and p.unidade = r.unidade
  union all
  select g.matricula, g.unidade, g.data, v.codigo,
         case when g.fora is null and fechamento_folha.fica_na_divisao(v.codigo, v.motivo) then g.pontos else 0 end,
         v.origem, v.motivo
    from mes
    join grade g on not mes.gravado
    left join fechamento_folha.presenca_dia m on m.data = g.data and m.matricula = g.matricula and m.unidade = g.unidade and m.origem = 'manual'
    left join cadastro c on c.matricula = g.matricula and c.data = g.data
    cross join lateral (select coalesce(g.fora, m.codigo, c.codigo, 'P') as codigo,
                               case when g.fora is not null then null when m.codigo is not null then 'manual' when c.codigo <> 'P' then c.origem end as origem,
                               case when g.fora is null and m.codigo is null and c.codigo <> 'P' then c.motivo end as motivo) v;
$$;

-- O que falta acertar no cadastro para o mês fechar: só o que pode mudar o valor de alguém. p_quem: só estas matrículas (nulo =
-- todas). Um ajuste manual no dia resolve a pendência daquele dia.
create or replace function fechamento_folha.pendencias_gorjeta(p_competencia text, p_quem text[] default null)
returns table (tipo text, unidade text, nome text, texto text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with equipe as (
    select e.* from fechamento_folha.equipe_gorjeta(p_competencia) e where p_quem is null or e.matricula = any(p_quem)
  ),
  aberto as (                                         -- dias da pessoa na divisão, ainda sem ajuste manual
    select e.matricula, e.nome, e.unidade, a.data_falta as data, a.tipo, a.devolutiva,
           coalesce(fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)) as codigo,
           exists (select 1 from dp_rh.escala_dias s where s.matricula = a.matricula and s.data = a.data_falta
                                                       and s.folga and s.folga_tipo is distinct from 'Curso') as folga
      from equipe e
      join dp_rh.ausencias a on a.matricula = e.matricula and a.data_falta between e.inicio and e.fim and not coalesce(a.excluido, false)
     where e.pontos > 0
       and not exists (select 1 from fechamento_folha.presenca_dia m
                        where m.data = a.data_falta and m.matricula = e.matricula and m.unidade = e.unidade and m.origem = 'manual')
  )
  select 'Cargo sem pontos', e.unidade, e.nome,
         'O cargo ' || coalesce(e.cargo, '(vazio)') || ', em ' || coalesce(e.departamento, '(vazio)') || ', não está em Cargos e Salários. Até lá, a pessoa fica fora da divisão.'
    from equipe e where not e.tem_cargo
  union all
  select 'Falta sem devolutiva', a.unidade, a.nome, 'Conta como falta em ' || string_agg(to_char(a.data, 'DD/MM'), ', ' order by a.data) || '.'
    from aberto a where a.codigo = 'F' and nullif(btrim(a.devolutiva), '') is null group by a.matricula, a.nome, a.unidade
  union all
  select 'Escala e absenteísmo diferentes', a.unidade, a.nome, 'Folga na escala e falta no absenteísmo em ' || string_agg(to_char(a.data, 'DD/MM'), ', ' order by a.data) || '. Conta como falta.'
    from aberto a where a.codigo = 'F' and a.folga group by a.matricula, a.nome, a.unidade
  union all
  select 'Ausência sem regra', a.unidade, a.nome, coalesce(a.tipo, '(vazio)') || ' em ' || string_agg(to_char(a.data, 'DD/MM'), ', ' order by a.data) || '. Conta como presente.'
    from aberto a where a.codigo is null group by a.matricula, a.nome, a.unidade, a.tipo
  union all
  select 'Suspensão sem o dia no absenteísmo', e.unidade, e.nome,
         'Sanção de ' || to_char(s.data_ocorrencia, 'DD/MM') || ', ' || s.dias_suspensao || case when s.dias_suspensao = 1 then ' dia' else ' dias' end || '. Falta o dia em que foi cumprida.'
    from equipe e
    join dp_rh.sancoes s on s.matricula = e.matricula and s.data_ocorrencia between e.inicio and e.fim
   where e.pontos > 0 and fechamento_folha.codigo_ausencia(s.tipo_sancao) = 'S' and s.dias_suspensao > 0
     and not exists (select 1 from dp_rh.ausencias a
                      where a.matricula = s.matricula and a.data_falta between s.data_ocorrencia - 3 and s.data_ocorrencia + 15 and not coalesce(a.excluido, false)
                        and coalesce(fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)) = 'S')
     and not exists (select 1 from fechamento_folha.presenca_dia m
                      where m.matricula = s.matricula and m.codigo = 'S' and m.data between s.data_ocorrencia - 3 and s.data_ocorrencia + 15);
$$;

-- ───────────── 8) Leitura da página ─────────────
-- Sem mês informado, abre no do último dia lançado.
create or replace function tata_plus.folha_gorjeta(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas   boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub     text[]  := tata_plus.minha_subarvore();
  v_valor   boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  v_calc    boolean;                                  -- mês aberto: a conta sai do cadastro
  v_dias    jsonb;
  v_exc     jsonb;
  v_pessoas jsonb;
  v_pend    jsonb   := '[]';
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k
   where k.competencia = coalesce(p_competencia, (select fechamento_folha.mes_do_dia(max(g.data)) from fechamento_folha.gorjeta_dia g),
                                  (select max(m.competencia) from fechamento_folha.competencias m));
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_calc := not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia);

  with ap as materialized (select * from fechamento_folha.apuracao(c.competencia)),
  provisao as (                                       -- dividida por quem estava na divisão no último dia do período, como na planilha
    select a.matricula, a.unidade, round(f.provisao * (1 - f.retencao_pct / 100) * a.pontos / nullif(sum(a.pontos) over (partition by a.unidade), 0), 6) as valor
      from ap a
      join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = a.unidade and f.provisao is not null
     where a.data = c.fim
  ),
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_gorjeta as pontos, r.gorjeta, r.admissao, r.demissao
      from fechamento_folha.resultado_mes r where r.competencia = c.competencia
    union all
    (select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.pontos, null, e.admissao, e.demissao
       from fechamento_folha.equipe_gorjeta(c.competencia) e where v_calc and e.pontos > 0 order by e.matricula, e.unidade, e.inicio)
  )
  select (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end,
                                                       'pontos', coalesce(s.pontos, 0)) order by g.data, g.unidade), '[]')
            from fechamento_folha.gorjeta_dia g
            left join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data
           where g.data between c.inicio and c.fim),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', a.matricula, 'unidade', a.unidade, 'data', a.data, 'codigo', a.codigo,
                                                       'pontos', a.pontos, 'origem', a.origem, 'motivo', a.motivo)), '[]')
            from ap a where (a.codigo <> 'P' or a.origem is not null) and (v_todas or a.matricula = any(v_sub))),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', q.matricula, 'nome', q.nome, 'unidade', q.unidade, 'departamento', q.departamento, 'cargo', q.cargo,
                                                       'pontos', q.pontos, 'gorjeta', case when v_valor then q.gorjeta end, 'provisao', case when v_valor then p.valor end,
                                                       'admissao', q.admissao, 'demissao', q.demissao)), '[]')
            from gente q left join provisao p on p.matricula = q.matricula and p.unidade = q.unidade
           where v_todas or q.matricula = any(v_sub))
    into v_dias, v_exc, v_pessoas;
  if v_calc then
    select coalesce(jsonb_agg(to_jsonb(q) order by q.tipo, q.nome), '[]') into v_pend
      from fechamento_folha.pendencias_gorjeta(c.competencia, case when v_todas then null else coalesce(v_sub, '{}') end) q;
  end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor, 'calculado', v_calc,
    'editar_presenca', coalesce(v_calc and fechamento_folha.gorjeta_lancavel(c.competencia) and tata_plus.pode_botao('governanca-kpis-rh-folha::editar-presenca'), false),
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia) from fechamento_folha.competencias k),
    -- dias que a página pode lançar ou corrigir
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim) order by k.competencia), '[]')
                    from fechamento_folha.competencias k where fechamento_folha.gorjeta_lancavel(k.competencia)),
    'lancados', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end) order by g.data), '[]')
                   from fechamento_folha.gorjeta_dia g join fechamento_folha.competencias k on g.data between k.inicio and k.fim
                  where fechamento_folha.gorjeta_lancavel(k.competencia)),
    -- até fevereiro/2025 o valor do dia já inclui o repique
    'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'retencao', f.retencao_pct,
                          'repique', case when v_valor then case when c.competencia > '2025-02' then coalesce(f.repique, 0) else 0 end end,
                          'provisao', case when v_valor then f.provisao end)), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- ───────────── 9) Ajuste manual do dia ─────────────
-- Vale mais que o cadastro. Sem código, volta ao automático.
create or replace function tata_plus.folha_presenca_salvar(p_matricula text, p_unidade text, p_data date, p_codigo text default null)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_comp text := fechamento_folha.mes_do_dia(p_data); v_pontos numeric;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::editar-presenca') is not true then
    raise exception 'Você não tem permissão para mudar a presença.' using errcode = '42501';
  end if;
  if (dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) or p_matricula = any(tata_plus.minha_subarvore())) is not true then
    raise exception 'Esta pessoa não é da sua equipe.' using errcode = '42501';
  end if;
  if p_codigo is not null and p_codigo not in ('P', 'F', 'S', 'A', 'L', 'AF', 'FO') then raise exception 'Situação inválida.'; end if;
  if fechamento_folha.gorjeta_lancavel(v_comp) is not true then
    raise exception 'Este dia é de um mês já pago, fechado ou com a etapa Gorjeta concluída.';
  end if;
  select e.pontos into v_pontos from fechamento_folha.equipe_gorjeta(v_comp) e
   where e.matricula = p_matricula and e.unidade = p_unidade and p_data between e.inicio and e.fim and e.pontos > 0;
  if not found then raise exception 'Nesse dia a pessoa não estava na divisão desta unidade.'; end if;

  if p_codigo is null then
    delete from fechamento_folha.presenca_dia q
     where q.data = p_data and q.matricula = p_matricula and q.unidade = p_unidade and q.origem = 'manual';
  else                                                -- os pontos do dia saem da apuração; aqui, a coluna só segue a trava da tabela
    insert into fechamento_folha.presenca_dia as q (data, matricula, unidade, codigo, pontos, origem)
    values (p_data, p_matricula, p_unidade, p_codigo, case when p_codigo = 'P' then v_pontos else 0 end, 'manual')
    on conflict (data, matricula, unidade) do update set codigo = excluded.codigo, pontos = excluded.pontos, origem = excluded.origem;
  end if;
  return jsonb_build_object('ok', true, 'competencia', v_comp);
end $$;

-- ───────────── 10) Acesso ─────────────
revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;
revoke all on function tata_plus.folha_gorjeta(text), tata_plus.folha_presenca_salvar(text, text, date, text) from public, anon;
grant execute on function tata_plus.folha_gorjeta(text), tata_plus.folha_presenca_salvar(text, text, date, text) to authenticated;

-- ───────────── 11) Primeira carga ─────────────
-- De onde veio quem trocou de unidade depois de 16/11/2026: da planilha de novembro ou, se não estava nela, da última ausência
-- registrada antes da troca. Daqui em diante, a rotina guarda cada troca no dia.
insert into fechamento_folha.lotacoes (matricula, desde, unidade, departamento)
select p.matricula, p.data_admissao, a.unidade, a.departamento
  from tata_plus.profiles p
  join tata_plus.colaborador_lotacao l on l.matricula = p.matricula and l.desde > greatest(p.data_admissao, date '2026-11-16')
  cross join lateral (
    select z.unidade, z.departamento
      from ((select 1 as ordem, r.unidade, r.departamento from fechamento_folha.resultado_mes r
              where r.competencia = '2026-11' and r.matricula = p.matricula order by r.gorjeta desc limit 1)
            union all
            (select 2, fechamento_folha.unidade_padrao(x.unidade), x.departamento from dp_rh.ausencias x
              where x.matricula = p.matricula and x.data_falta < l.desde and nullif(btrim(x.unidade), '') is not null order by x.data_falta desc limit 1)) z
     order by z.ordem limit 1) a
 where a.unidade is distinct from fechamento_folha.unidade_padrao(p.unidade)
on conflict (matricula, desde) do nothing;

select fechamento_folha.rotina_diaria();

-- Desconto da provisão em dezembro/2026 (resposta do usuário, 23/12/2026): duas das quatro parcelas no Itaim, nenhuma em Pinheiros.
update fechamento_folha.faturamento_mes d
   set provisao = -2 * n.provisao / 4
  from fechamento_folha.faturamento_mes n
 where d.competencia = '2026-12' and d.unidade = 'Itaim' and d.provisao is null
   and n.competencia = '2026-11' and n.unidade = d.unidade and n.provisao > 0;

-- 11h40 UTC = 8h40 em São Paulo; o RHID entra às 8h.
select cron.schedule('folha-base-diaria', '40 11 * * *', $$select fechamento_folha.rotina_diaria()$$);

-- ───────────── 12) Conferência ─────────────
-- Qualquer diferença desfaz tudo.
do $$
declare
  v_novos  text[] := array['origem', 'motivo', 'provisao'];
  v_mudou  text;
  v_manual integer;
  v_antes  numeric;
  v_depois numeric;
  r        record;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);

  -- mês importado: mesma leitura de antes, fora os campos novos
  select string_agg(a.competencia || ' ' || x.campo, ', ') into v_mudou
    from folha_antes a
    cross join lateral (select tata_plus.folha_gorjeta(a.competencia) as lido) b
    cross join lateral jsonb_object_keys(a.lido) x(campo)
   where case when jsonb_typeof(a.lido -> x.campo) = 'array'
              then (select jsonb_agg(e order by e) from jsonb_array_elements(a.lido -> x.campo) e)
                   is distinct from (select jsonb_agg(e - v_novos order by e - v_novos) from jsonb_array_elements(b.lido -> x.campo) e)
              else a.lido -> x.campo is distinct from b.lido -> x.campo end;
  if v_mudou is not null then raise exception 'Mês importado mudou: %', v_mudou; end if;
  if (select count(*) from folha_antes) = 0 then raise exception 'Nenhum mês importado para comparar.'; end if;

  -- dezembro: a equipe entrou e cada pessoa tem uma linha por dia
  select count(*) as linhas, count(distinct (a.matricula, a.unidade, a.data)) as unicas, count(distinct (a.matricula, a.unidade)) as pessoas,
         count(distinct a.unidade) as unidades, count(*) filter (where a.pontos is null or a.pontos < 0) as ruins into r
    from fechamento_folha.apuracao('2026-12') a;
  if r.unidades <> 2 or r.linhas <> r.unicas or r.linhas <> r.pessoas * 30 or r.ruins > 0 then raise exception 'Apuração de dezembro com erro: %', to_jsonb(r); end if;

  -- ajuste manual: tira a pessoa do dia, volta ao automático e não deixa nada gravado
  select count(*) into v_manual from fechamento_folha.presenca_dia q where q.origem = 'manual';
  select a.* into r from fechamento_folha.apuracao('2026-12') a where a.codigo = 'P' and a.origem is null order by a.matricula, a.data limit 1;
  select sum(a.pontos) into v_antes from fechamento_folha.apuracao('2026-12') a where a.unidade = r.unidade and a.data = r.data;
  begin
    perform tata_plus.folha_presenca_salvar(r.matricula, r.unidade, r.data, 'F');
    select sum(a.pontos) into v_depois from fechamento_folha.apuracao('2026-12') a where a.unidade = r.unidade and a.data = r.data;
    if v_depois <> v_antes - r.pontos then raise exception 'O ajuste manual não saiu na divisão.'; end if;
    perform tata_plus.folha_presenca_salvar(r.matricula, r.unidade, r.data, null);
    select sum(a.pontos) into v_depois from fechamento_folha.apuracao('2026-12') a where a.unidade = r.unidade and a.data = r.data;
    if v_depois <> v_antes then raise exception 'O dia não voltou ao automático.'; end if;
    raise exception 'desfazer' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if (select count(*) from fechamento_folha.presenca_dia q where q.origem = 'manual') <> v_manual then raise exception 'O teste deixou ajuste gravado.'; end if;

  -- acessos
  if has_function_privilege('anon', 'tata_plus.folha_gorjeta(text)', 'execute')
     or has_function_privilege('anon', 'tata_plus.folha_presenca_salvar(text, text, date, text)', 'execute')
     or not has_function_privilege('authenticated', 'tata_plus.folha_presenca_salvar(text, text, date, text)', 'execute')
     or has_table_privilege('authenticated', 'fechamento_folha.pessoa_mes', 'select')
     or has_function_privilege('authenticated', 'fechamento_folha.apuracao(text)', 'execute') then
    raise exception 'Acesso errado nas funções novas.';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes;
