-- Folha de Pagamento: o feriado trabalhado passa a vir sozinho da página de Feriados, da competência janeiro/2027 (16/12 a 15/01) em diante.
-- Entra o que está decidido como Pagamento. Até dezembro/2026 é histórico: vale o que está gravado em resultado_mes, e nada muda.
-- Este arquivo não traz dado de pessoa e não muda a tabela de feriados.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que a Prêmio + Gorjeta mostra do histórico.
do $$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.variavel_pessoa(text)', '466ee4f128a1f45d76ffa01e4ff6742f'),
                 ('tata_plus.folha_premio_gorjeta(text,integer)', '60b22110200a34c46e11a9e44c955147'),
                 ('fechamento_folha.pagamento_pessoa(text)', '0b7dfc7f3e5239523dc1b47a3c5cebc8'),
                 ('fechamento_folha.itens_mes(text,boolean)', '451d16976bc71b8406763ac1b86f2cb7'),
                 ('tata_plus.folha_envio_gerar(text)', '48b4d6e79ea3c0a692c268954f4ea36a'),
                 ('fechamento_folha.retrato(text)', '769166bc7bb03c1471c4f6e302439ca0'),
                 ('fechamento_folha.gravar_foto(text)', '0115f737bf8356dde3ab3ec887947e33'),
                 ('tata_plus.folha_fechamento(text)', '1b31d715d93f7a3cf47e0b232418647a'),
                 ('fechamento_folha.banco_horas_mes(text,text)', '32c502752a09e5e1fc8ab9f21fd23c48')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  if exists (select 1 from fechamento_folha.lancamentos l where l.tipo_id = 'feriado') then raise exception 'Já existe Feriado trabalhado lançado à mão: ver o que fazer com ele antes de aplicar.'; end if;
  perform set_config('lock_timeout', '5s', true);     -- com alguém gravando, desiste em vez de segurar a página
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', md5((tata_plus.folha_premio_gorjeta('2026-12', 99) - 'banco_horas')::text), false);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────── 1) Quem recebe ─────────────
-- Estagiário não recebe feriado, mesmo marcado como Pagamento (decisão do usuário, 31/12/2026). É pelo cargo, como o resto da Folha já faz.
-- Com a pessoa e o dia, olha também o mês em que o feriado caiu: quem era estagiário na foto dele não passa a receber depois de contratado.
create function fechamento_folha.feriado_recebe(p_cargo text, p_matricula text default null, p_data date default null)
returns boolean
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select coalesce(p_cargo, '') !~* 'estagi'
     and not exists (select 1 from fechamento_folha.competencias c join fechamento_folha.pagamento_mes p on p.competencia = c.competencia
                      where p_data between c.inicio and c.fim and p.matricula = p_matricula and p.cargo ~* 'estagi');
$$;

-- ───────────── 2) Quais feriados entram e quanto valem ─────────────
-- Um por linha, só no mês aberto. Entram os do período e, no primeiro mês aberto, os de meses já fechados que só foram decididos depois.
-- O que já foi pago está na foto do Fechamento (partes[].feriados de pagamento_mes) e não volta, mesmo que mudem a decisão ou as horas.
-- Sem decisão não segura o fechamento: fica para o mês seguinte. Quem saiu no período recebe na rescisão: fica fora. situacao: entra, sem decisão, sem horas de contrato (PJ em Direitos) ou estagiário.
create function fechamento_folha.feriado_dias(p_competencia text)
returns table (matricula text, nome text, unidade text, data date, feriado text, minutos integer, situacao text, salario numeric, horas_mes integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, case when exists (select 1 from fechamento_folha.competencias a where a.competencia >= '2027-01' and a.competencia < c.competencia and not a.fechada) then c.inicio
                                 else (select a.inicio from fechamento_folha.competencias a where a.competencia = '2027-01') end as desde
      from fechamento_folha.competencias c
     where c.competencia = p_competencia and c.competencia >= '2027-01' and not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia)
  ),
  equipe as materialized (select e.* from mes cross join lateral fechamento_folha.equipe_mes(p_competencia) e where (e.demissao <= mes.fim) is not true),
  feriado as (
    select h.matricula, h.data_feriado as data, nullif(btrim(h.feriado_nome), '') as feriado, h.decisao is null as falta, substring(h.horas from '^([0-9]+)h')::integer * 60 + coalesce(substring(h.horas from 'h([0-9]+)m')::integer, 0) as minutos
      from mes
      join dp_rh.feriados_horas h on h.data_feriado between mes.desde and mes.fim and (h.decisao = 'Pagamento' or h.decisao is null)
     where h.data_feriado >= mes.inicio
        or (exists (select 1 from fechamento_folha.competencias k join fechamento_folha.pagamento_mes p on p.competencia = k.competencia where h.data_feriado between k.inicio and k.fim and p.matricula = h.matricula)
            and not exists (select 1 from fechamento_folha.pagamento_mes p cross join lateral jsonb_array_elements(p.partes) u cross join lateral jsonb_array_elements(coalesce(u -> 'feriados', '[]')) d
                             where p.matricula = h.matricula and (d ->> 'data')::date = h.data_feriado))
  )
  select f.matricula, u.nome, e.unidade, f.data, f.feriado, f.minutos, s.situacao, u.salario, u.horas_mes
    from feriado f
    cross join lateral (select q.nome, q.cargo, q.salario, q.horas_mes from equipe q where q.matricula = f.matricula order by q.inicio desc limit 1) u   -- o salário e o contrato do fim do período, como no banco de horas
    cross join lateral (select q.unidade from equipe q where q.matricula = f.matricula and (q.horas_mes > 0 or u.horas_mes is null)
                         order by f.data between q.inicio and q.fim desc, q.inicio desc limit 1) e   -- a unidade em que a pessoa estava no dia
    cross join lateral (select case when u.horas_mes is null then 'sem horas de contrato' when not fechamento_folha.feriado_recebe(u.cargo, f.matricula, f.data) then 'estagiário' when f.falta then 'sem decisão' else 'entra' end as situacao) s
   where f.minutos > 0 and (not f.falta or s.situacao = 'sem decisão');
$$;

-- Por pessoa e unidade. No mês aberto, a conta; com a foto gravada (e em todo o histórico), a foto.
-- A hora é a do banco de horas: salário ÷ horas do contrato da pessoa em Direitos. No feriado, em dobro. As horas do mês somam antes e são arredondadas em centésimos, como a folha faz.
create function fechamento_folha.feriado_pessoa(p_competencia text)
returns table (matricula text, unidade text, minutos integer, valor numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select r.matricula, r.unidade, r.feriado_minutos, r.feriado from fechamento_folha.resultado_mes r where r.competencia = p_competencia and coalesce(r.feriado_minutos, r.feriado) is not null
  union all
  select a.matricula, a.unidade, a.minutos::integer, round(v.total * a.ate / a.todos, 2) - round(v.total * (a.ate - a.minutos) / a.todos, 2)   -- em duas unidades, a última fica com a sobra de centavos
    from (select x.*, sum(x.minutos) over (partition by x.matricula order by x.unidade) as ate, sum(x.minutos) over (partition by x.matricula) as todos
            from (select d.matricula, d.unidade, max(d.salario) as salario, max(d.horas_mes) as horas_mes, sum(d.minutos) as minutos
                    from fechamento_folha.feriado_dias(p_competencia) d where d.situacao = 'entra' group by d.matricula, d.unidade) x) a
    cross join lateral (select round(nullif(a.salario, 0) * 2 * round(a.todos / 60.0, 2) / a.horas_mes, 2) as total) v;
$$;

-- ───────────── 3) As mesmas horas não saem também no banco de horas ─────────────
-- O RHID soma as horas do feriado ao saldo e só tira depois, com uma baixa dos mesmos minutos (de um feriado ou de feriados seguidos), às vezes já no período seguinte.
-- Aqui, por pessoa, as horas de feriado decididas como Pagamento e que ainda estão no saldo no dia em que ele é lido.
create function fechamento_folha.feriado_sem_baixa(p_competencia text, p_matricula text default null)
returns table (matricula text, minutos integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.inicio as desde, fechamento_folha.dia_do_saldo(p_competencia) as dia from fechamento_folha.competencias c where c.competencia = '2027-01' and p_competencia >= '2027-01'),
  feriado as (                                        -- no_saldo: o que o RHID somou naquele dia
    select h.matricula, h.data_feriado as data, substring(h.horas from '^([0-9]+)h')::integer * 60 + coalesce(substring(h.horas from 'h([0-9]+)m')::integer, 0) as minutos, greatest(0, d.bh_dia_min) as no_saldo
      from mes
      join dp_rh.feriados_horas h on h.data_feriado between mes.desde and mes.dia and h.decisao = 'Pagamento' and (p_matricula is null or h.matricula = p_matricula) and fechamento_folha.feriado_recebe(null, h.matricula, h.data_feriado)
      left join dp_rh.ponto_dia d on d.matricula = h.matricula and d.data = h.data_feriado
  ),
  seguidos as (                                       -- um só ou vários seguidos, baixados de uma vez
    select a.matricula, z.data, (select sum(x.minutos) from feriado x where x.matricula = a.matricula and x.data between a.data and z.data) as minutos
      from feriado a join feriado z on z.matricula = a.matricula and z.data between a.data and a.data + 62
  ),
  baixa as (                                          -- vez: cada feriado explica uma baixa só
    select d.matricula, d.data, -d.bh_ajustado_min as minutos, row_number() over (partition by d.matricula, d.bh_ajustado_min order by d.data) as vez
      from mes join dp_rh.ponto_dia d on d.data between mes.desde and mes.dia where d.bh_ajustado_min < 0 and d.matricula in (select f.matricula from feriado f)
  )
  select f.matricula, greatest(0, sum(least(f.minutos, f.no_saldo)) - coalesce((select sum(b.minutos) from baixa b where b.matricula = f.matricula
                                    and b.vez <= (select count(*) from seguidos s where s.matricula = b.matricula and s.minutos = b.minutos and s.data <= b.data)), 0))::integer
    from feriado f group by f.matricula;
$$;

-- A de antes. O saldo já vem sem as horas que a folha paga como feriado.
create or replace function fechamento_folha.banco_horas_mes(p_competencia text, p_matricula text default null)
returns table (matricula text, nome text, saldo integer, saldo_real integer, pagar integer, enviado integer, salario numeric, horas_mes integer, valor_hora numeric, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.fim, fechamento_folha.dia_do_saldo(c.competencia) as dia from fechamento_folha.competencias c where c.competencia = p_competencia),
  pessoa as (
    select distinct on (e.matricula) e.matricula, e.nome, e.cargo, e.salario, e.horas_mes, case when e.demissao <= mes.fim then e.demissao end as demissao
      from mes cross join fechamento_folha.equipe_mes(p_competencia) e where p_matricula is null or e.matricula = p_matricula order by e.matricula, e.inicio desc
  ),
  lancado as (
    select l.matricula, sum(l.minutos) filter (where l.envio is null) as pagar, sum(l.minutos) filter (where l.envio is not null) as enviado
      from fechamento_folha.lancamentos l where l.competencia = p_competencia and l.minutos > 0 group by l.matricula
  )
  select p.matricula, p.nome, case when p.demissao is null then greatest(0, s.saldo_real) else 0 end, s.saldo_real, coalesce(l.pagar, 0)::integer, coalesce(l.enviado, 0)::integer,
         p.salario, p.horas_mes, case when p.salario > 0 then p.salario * 1.5 / p.horas_mes end, p.demissao
    from pessoa p
    cross join mes
    left join lateral (select d.bh_final_min from dp_rh.ponto_dia d where d.matricula = p.matricula and d.data <= mes.dia order by d.data desc limit 1) r on true
    left join lancado l on l.matricula = p.matricula
    left join fechamento_folha.horas_sem_baixa(p_competencia, p_matricula) a on a.matricula = p.matricula
    left join fechamento_folha.feriado_sem_baixa(p_competencia, p_matricula) f on f.matricula = p.matricula and fechamento_folha.feriado_recebe(p.cargo)
    cross join lateral (select (r.bh_final_min - coalesce(l.enviado, 0) - coalesce(a.minutos, 0) - coalesce(f.minutos, 0))::integer as saldo_real) s;
$$;

-- ───────────── 4) Prêmio + Gorjeta e Fechamento ─────────────
-- A de antes. Quem só tem feriado a receber também ganha a sua linha. O total continua sem o feriado.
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
      left join (select x.* from mes cross join lateral fechamento_folha.feriado_pessoa(mes.competencia) x where not mes.gravado) f on f.matricula = e.matricula and f.unidade = e.unidade
     where e.ponto_gorjeta > 0 or e.ponto_premio > 0 or l.matricula is not null or f.matricula is not null
  )
  select q.matricula, q.nome, q.unidade, q.departamento, q.cargo, q.admissao, q.demissao, q.pontos, d.dias, d.dias_periodo, q.gorjeta, q.premio, q.banco_horas, q.bonificacao,
         q.gorjeta + coalesce(q.premio, 0) + coalesce(q.banco_horas, 0) + coalesce(q.bonificacao, 0)
    from gente q
    left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade;
$$;

-- A de antes. O feriado vem de feriado_pessoa: no histórico e no mês fechado, é o mesmo que estava gravado.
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
  v_antes boolean;                                    -- mês de antes de janeiro/2024: só o que está gravado, sem conta nenhuma
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao())
     and (k.competencia >= '2024-01' or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia));
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_antes := c.competencia < '2024-01';

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', case when v_antes then (select count(distinct r.competencia) from fechamento_folha.resultado_mes r where r.competencia <= c.competencia)
                        else (select count(*) from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia) end,
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null), 'premio_nota', o.nota) order by k.competencia)
                from fechamento_folha.competencias k
                left join fechamento_folha.premio_notas(v_valor, case when not v_todas then v_sub end) o on o.competencia = k.competencia
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true where k.competencia >= '2024-01'),
    -- os de antes, à parte: as outras abas e a tela de hoje não contam com eles. completo verdadeiro: há algo além da gorjeta. Os encargos vêm em cada linha, em R$, e não em %
    'meses_anteriores', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', null, 'inss', null, 'completo', x.completo, 'premio_nota', null) order by k.competencia), '[]')
                           from fechamento_folha.competencias k
                           join (select r.competencia, bool_or(num_nonnulls(r.premio, r.banco_horas, r.bonificacao, r.feriado) > 0) as completo from fechamento_folha.resultado_mes r where r.competencia < '2024-01' group by r.competencia) x on x.competencia = k.competencia),
    'linhas', case when v_antes then (                -- o que foi gravado de cada pessoa. O que não existe vem nulo, e o total soma só o que existe
               select coalesce(jsonb_agg(jsonb_build_object('competencia', r.competencia, 'matricula', r.matricula, 'nome', r.nome, 'unidade', r.unidade, 'departamento', r.departamento, 'cargo', r.cargo,
                                                            'admissao', r.admissao, 'demissao', s.saida, 'pontos', nullif(r.ponto_premio, 0), 'ponto_gorjeta', nullif(r.ponto_gorjeta, 0), 'dias', r.dias, 'dias_periodo', r.dias_periodo, 'mes_pct', r.mes_pct,
                                                            'gorjeta', case when v_valor then r.gorjeta end, 'premio', case when v_valor then r.premio end, 'banco_horas', case when v_valor then r.banco_horas end,
                                                            'bonificacao', case when v_valor then r.bonificacao end, 'total', case when v_valor then r.gorjeta + coalesce(r.premio, 0) + coalesce(r.banco_horas, 0) + coalesce(r.bonificacao, 0) end,
                                                            'feriado', case when v_valor then r.feriado end, 'feriado_minutos', case when v_valor then r.feriado_minutos end,
                                                            'encargos', case when v_valor and h.matricula is not null then jsonb_build_object('fgts', h.fgts, 'inss', h.inss) end) order by r.competencia, r.nome, r.matricula, r.unidade), '[]')
                 from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia <= c.competencia order by x.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 join fechamento_folha.resultado_mes r on r.competencia = m.competencia
                 left join fechamento_folha.saidas() s on s.matricula = r.matricula
                 left join fechamento_folha.gorjeta_encargos_historico h on h.competencia = r.competencia and h.matricula = r.matricula and h.unidade = r.unidade
                where v_todas or r.matricula = any(v_sub))
              else (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', coalesce(s.saida, v.demissao), 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end,
                                                            'feriado', case when v_valor then v.feriado end, 'feriado_minutos', case when v_valor then v.feriado_minutos end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral (select x.*, f.valor as feriado, f.minutos as feriado_minutos from fechamento_folha.variavel_pessoa(m.competencia) x   -- o feriado não entra no total
                                       left join fechamento_folha.feriado_pessoa(m.competencia) f on f.matricula = x.matricula and f.unidade = x.unidade) v
                 left join fechamento_folha.saidas() s on s.matricula = v.matricula
                where v_todas or v.matricula = any(v_sub)) end,
    'transferencias', case when v_antes then '[]' else (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))) end,
    -- só no mês aberto, de janeiro/2027 em diante: todos do mês, mesmo sem horas a pagar. saldo_real é o que se mostra; saldo, o limite
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'saldo_real', b.saldo_real, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes, 'demissao', b.demissao,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where v_todas or b.matricula = any(v_sub))) end);
end $$;

-- A de antes. O feriado entra nos extras, e partes[].feriados diz quais são: na foto, é o que mostra que já foram pagos.
create or replace function fechamento_folha.pagamento_pessoa(p_competencia text)
returns table(matricula text, nome text, unidade text, departamento text, cargo text, admissao date, demissao date, dias integer, dias_periodo integer, salario numeric, fixo numeric, gorjeta numeric, premio numeric, extras numeric, descontos numeric, adiantamentos numeric, total numeric, partes jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.competencia, c.fim - c.inicio + 1 as dias, exists (select 1 from fechamento_folha.pagamento_mes f where f.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  base as materialized (select x.* from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where not mes.gravado),
  equipe as materialized (select e.*, f.dias from base e join fechamento_folha.dias_folha(p_competencia) f on f.matricula = e.matricula and f.inicio = e.inicio),
  pessoa as (
    select distinct on (e.matricula) e.*, sum(e.dias) over (partition by e.matricula) as na_empresa, sum(e.salario * e.dias) over (partition by e.matricula) as fixo
      from equipe e order by e.matricula, e.inicio desc
  ),
  feriado as materialized (
    select d.matricula, d.unidade, jsonb_build_object('feriados', jsonb_agg(jsonb_build_object('data', d.data, 'minutos', d.minutos) order by d.data)) as dias
      from fechamento_folha.feriado_dias(p_competencia) d where d.situacao = 'entra' group by d.matricula, d.unidade
  ),
  parte as (
    select q.matricula, coalesce(sum(g.gorjeta), 0) as gorjeta, coalesce(sum(p.premio), 0) as premio,
           jsonb_agg(jsonb_build_object('unidade', q.unidade, 'departamento', q.departamento, 'dias', d.dias, 'presentes', coalesce(a.dias, 0), 'pontos_gorjeta', case when q.unidade in ('Itaim', 'Pinheiros') then q.ponto_gorjeta else 0 end,
                                        'gorjeta', coalesce(g.gorjeta, 0), 'pontos_premio', q.ponto_premio, 'valor_ponto', r.valor_ponto, 'premio_descontos', coalesce(p.descontos, 0),
                                        'premio_bonus', coalesce(p.bonus, 0), 'premio_acrescimo', case when p.matricula is null then 0 else coalesce(ac.valor, 0) end, 'zerado_por', p.zerado_por,
                                        'zerado_texto', case when p.zerado_por = 'Demissão em ' || to_char(q.demissao, 'DD/MM/YYYY') then p.zerado_por else z.texto end, 'falta_apurar', coalesce(p.falta_apurar, false), 'premio', coalesce(p.premio, 0)) || coalesce(f.dias, '{}') order by q.inicio) as partes
      from (select distinct on (e.matricula, e.unidade) e.* from equipe e order by e.matricula, e.unidade, e.inicio desc) q
      left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade
      left join feriado f on f.matricula = q.matricula and f.unidade = q.unidade
      left join fechamento_folha.gorjeta_pessoa(p_competencia) g on g.matricula = q.matricula and g.unidade = q.unidade
      left join fechamento_folha.premio_pessoa(p_competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
      left join lateral (                              -- por que zerou, por extenso: as faltas e os atestados com a contagem; a meta marcada à mão, pelo nome. Sem R$
        select string_agg(y.texto, ' e ' order by y.ordem) as texto
          from (select case when x.manual is null and m.automatica = 'faltas' then replace(x.detalhe, ' e 0 suspensão', '')
                            when x.manual is null and m.automatica = 'atestados' then replace(x.detalhe, ', com o período anterior', ' nos últimos 60 dias')
                            else btrim(regexp_replace(m.nome, 'R\$\s*[0-9.,]*\s*', '', 'g')) end as texto, min(m.ordem) as ordem
                  from jsonb_to_recordset(p.metas) x(meta_id bigint, resultado text, manual text, detalhe text) join fechamento_folha.premio_metas m on m.id = x.meta_id where x.resultado = 'zera' group by 1) y) z on true
      left join fechamento_folha.premio_acrescimos ac on ac.competencia = p_competencia and ac.matricula = q.matricula and ac.unidade = q.unidade
      left join (select x.matricula, x.unidade, count(*) as dias from fechamento_folha.apuracao(p_competencia) x where x.pontos > 0 group by x.matricula, x.unidade) a on a.matricula = q.matricula and a.unidade = q.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = q.unidade
     group by q.matricula
  ),
  lancado as (
    select l.matricula, sum(l.valor) filter (where l.grupo = 'extras') as extras, sum(l.valor) filter (where l.grupo = 'descontos') as descontos, sum(l.valor) filter (where l.grupo = 'adiantamentos') as adiantamentos
      from (select x.matricula, x.grupo, x.valor from fechamento_folha.lancamentos_mes(p_competencia) x
            union all select f.matricula, 'extras', f.valor from fechamento_folha.feriado_pessoa(p_competencia) f) l group by l.matricula
  )
  select p.matricula, p.nome, p.unidade, p.departamento, p.cargo, p.admissao, p.demissao, p.na_empresa::integer, mes.dias, round(p.salario, 2),
         v.fixo, q.gorjeta, q.premio, v.extras, v.descontos, v.adiantamentos, v.fixo + q.gorjeta + q.premio + v.extras - v.descontos - v.adiantamentos, q.partes
    from pessoa p
    cross join mes
    join parte q on q.matricula = p.matricula
    left join lancado l on l.matricula = p.matricula
    cross join lateral (select round(coalesce(p.fixo, 0) / mes.dias, 2) as fixo, coalesce(l.extras, 0) as extras, coalesce(l.descontos, 0) as descontos, coalesce(l.adiantamentos, 0) as adiantamentos) v
  union all
  select f.matricula, f.nome, f.unidade, f.departamento, f.cargo, f.admissao, f.demissao, f.dias, f.dias_periodo, f.salario, f.fixo, f.gorjeta, f.premio, f.extras, f.descontos, f.adiantamentos, f.total, f.partes
    from fechamento_folha.pagamento_mes f where f.competencia = p_competencia;
$$;

-- ───────────── 5) O recado para a contabilidade ─────────────
-- As horas de feriado enviadas ficam em correcoes, uma linha por envio: é com a última que a próxima mudança é comparada. Só o envio grava: não se digita.
alter table fechamento_folha.correcoes
  drop constraint correcoes_campo,
  add constraint correcoes_campo check (campo in ('cargo', 'unidade', 'depto', 'cc', 'salario', 'vt', 'outro', 'feriado')),
  add constraint correcoes_feriado check (campo <> 'feriado' or envio is not null);

-- O lançamento manual sai da lista, para não pagar duas vezes. O tipo continua na tabela.
update fechamento_folha.lancamento_tipos t set ativo = false where t.id = 'feriado';

-- A de antes, com as horas de feriado: um recado na primeira vez e outro a cada mudança depois de enviado.
create or replace function fechamento_folha.itens_mes(p_competencia text, p_valores boolean)
returns table (matricula text, envio integer, item jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.* from fechamento_folha.competencias c where c.competencia = p_competencia),
  folha as materialized (select distinct f.matricula from fechamento_folha.dias_folha(p_competencia) f),
  entrou as materialized (select distinct x.matricula from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where x.admissao between mes.inicio and mes.fim),
  premio as materialized (                            -- só depois do primeiro envio com a Premiação concluída
    select x.matricula, sum(x.premio) as valor from mes cross join lateral fechamento_folha.premio_pessoa(mes.competencia) x
     where exists (select 1 from fechamento_folha.premio_enviado y where y.competencia = mes.competencia) group by x.matricula
  ),
  recado as (
    select l.matricula, l.envio, l.texto as enviado,
           case when l.em_horas then 'Pagamento banco de horas 50% ' || fechamento_folha.horas(l.minutos) else l.nome || ' ' || fechamento_folha.reais(l.valor, p_valores) end || coalesce(' (' || l.obs || ')', '') as texto,
           jsonb_build_object('origem', 'lancamento', 'aba', 'Lançamentos', 'id', l.id, 'tipo', l.tipo_id, 'nome', l.nome, 'sentido', l.sentido, 'minutos', l.minutos, 'horas_mes', l.horas_mes, 'valor', case when p_valores then l.valor end, 'obs', l.obs) as item
      from fechamento_folha.lancamentos_mes(p_competencia) l
    union all
    select c.matricula, c.envio, c.texto,
           case c.campo when 'outro' then c.obs
                        when 'feriado' then c.texto
                        when 'vt'    then c.para || ' vale-transporte (6%)' || coalesce(' (' || c.obs || ')', '')
                        else 'Corrigir ' || lower(k.nome) || coalesce(': ' || v.de, '') || ' para ' || v.para || coalesce(' (' || c.obs || ')', '') end,
           jsonb_build_object('origem', case c.campo when 'feriado' then 'feriado' else 'correcao' end, 'aba', 'Lançamentos', 'id', c.id, 'campo', c.campo, 'nome', k.nome, 'de', case when p_valores or c.campo <> 'salario' then c.de end,
                              'para', case when p_valores or c.campo <> 'salario' then c.para end, 'obs', c.obs) || case c.campo when 'feriado' then '{"sentido": 1}' else '{}' end::jsonb
      from fechamento_folha.correcoes c
      join (values ('cargo', 'Cargo'), ('unidade', 'Unidade'), ('depto', 'Departamento'), ('cc', 'Centro de custo'), ('salario', 'Salário'), ('vt', 'Vale-transporte'), ('outro', 'Outro recado'), ('feriado', 'Feriado trabalhado')) k(campo, nome) on k.campo = c.campo
      cross join lateral (select case c.campo when 'salario' then fechamento_folha.reais(c.de::numeric, p_valores) else c.de end as de,
                                 case c.campo when 'salario' then fechamento_folha.reais(c.para::numeric, p_valores) else c.para end as para) v
     where c.competencia = p_competencia
    union all                                         -- as horas de feriado de agora contra as da última vez
    select f.matricula, null, null, case when a.para is null then 'Feriado trabalhado 100% ' else 'Alterar feriado trabalhado para ' end || f.horas,
           jsonb_build_object('origem', 'feriado', 'aba', 'Lançamentos', 'campo', 'feriado', 'nome', 'Feriado trabalhado', 'sentido', 1, 'de', a.para, 'para', f.horas, 'minutos', f.minutos, 'valor', case when p_valores then f.valor end)
      from mes
      cross join lateral (select q.matricula, coalesce(sum(x.minutos), 0)::integer as minutos, sum(x.valor) as valor, fechamento_folha.horas(coalesce(sum(x.minutos), 0)::integer) as horas
                            from folha q left join fechamento_folha.feriado_pessoa(mes.competencia) x on x.matricula = q.matricula group by q.matricula) f
      left join (select distinct on (x.matricula) x.matricula, x.para from fechamento_folha.correcoes x where x.competencia = p_competencia and x.campo = 'feriado' order by x.matricula, x.id desc) a on a.matricula = f.matricula
     where mes.competencia >= '2027-01' and f.horas <> coalesce(a.para, '0:00')
    union all
    select a.matricula, a.envio, a.texto,
           coalesce(nullif(concat_ws(' - ', case when a.assistencial then 'Contribuição assistencial' end, case when a.vale_refeicao then 'Vale-refeição (1%)' end, case when a.vale_transporte then 'Vale-transporte (6%)' end), ''), 'Sem descontos'),
           jsonb_build_object('origem', 'admissao', 'aba', 'Admissões', 'nome', 'Admissão', 'assistencial', a.assistencial, 'vale_refeicao', a.vale_refeicao, 'vale_transporte', a.vale_transporte)
      from (select coalesce(d.matricula, e.matricula) as matricula, d.envio, d.texto, coalesce(d.assistencial, true) as assistencial, coalesce(d.vale_refeicao, true) as vale_refeicao,
                   coalesce(d.vale_transporte, true) as vale_transporte, e.matricula is not null as entrou
              from (select x.matricula from entrou x join folha f on f.matricula = x.matricula) e
              full join (select x.* from fechamento_folha.admissao_descontos x where x.competencia = p_competencia) d on d.matricula = e.matricula) a
     where a.entrou or a.envio is not null
    union all
    select q.matricula, q.envio, q.texto, 'Alterar valor de premiação para ' || fechamento_folha.reais(q.valor, p_valores),
           jsonb_build_object('origem', 'premio', 'aba', 'Lançamentos', 'nome', 'Premiação alterada', 'valor', case when p_valores then q.valor end)
      from (select x.matricula, x.envio, x.texto, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia and x.texto is not null
            union all                                 -- o que a contabilidade tem contra a conta de agora
            select coalesce(a.matricula, b.matricula), null, null, coalesce(b.valor, 0)
              from (select distinct on (x.matricula) x.matricula, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia order by x.matricula, x.envio desc) a
              full join (select x.* from premio x join folha f on f.matricula = x.matricula) b on b.matricula = a.matricula
             where coalesce(a.valor, 0) <> coalesce(b.valor, 0)) q
  )
  select r.matricula, r.envio, r.item || jsonb_build_object('matricula', r.matricula, 'colaborador', coalesce(f.nome, btrim(p.nome)), 'envio', r.envio, 'texto', case when p_valores then coalesce(r.enviado, r.texto) else r.texto end)
    from recado r
    join mes on r.envio is not null or not mes.fechada
    left join tata_plus.profiles p on p.matricula = r.matricula
    left join fechamento_folha.pagamento_mes f on f.competencia = p_competencia and f.matricula = r.matricula;
$$;

-- A de antes. Guarda também as horas de feriado que foram no arquivo.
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
         (select jsonb_object_agg(q.matricula, q.valor) from (select p.matricula, sum(p.premio) as valor from fechamento_folha.premio_pessoa(p_competencia) p
                                                                         where p.matricula in (select f.matricula from fechamento_folha.dias_folha(p_competencia) f) group by p.matricula) q)
    into v_itens, v_premios;
  if v_itens is null then raise exception 'Não há nada a enviar.'; end if;
  select string_agg(distinct i ->> 'colaborador', ', ') into v_quem from jsonb_array_elements(v_itens) i
   where i ->> 'origem' in ('lancamento', 'correcao') and i ->> 'matricula' not in (select f.matricula from fechamento_folha.dias_folha(p_competencia) f);
  if v_quem is not null then raise exception 'Fora do Fechamento deste mês, com lançamento a enviar: %. Exclua o lançamento antes de gerar o arquivo.', v_quem; end if;
  insert into fechamento_folha.envios (competencia, numero)
  select p_competencia, coalesce(max(e.numero), 0) + 1 from fechamento_folha.envios e where e.competencia = p_competencia returning numero into v_num;

  update fechamento_folha.lancamentos l set envio = v_num, texto = i.texto, valor = i.valor, horas_mes = i.horas_mes
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text, valor numeric, horas_mes integer) where i.origem = 'lancamento' and l.id = i.id;
  update fechamento_folha.correcoes c set envio = v_num, texto = i.texto
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text) where i.origem = 'correcao' and c.id = i.id;
  insert into fechamento_folha.correcoes (competencia, matricula, campo, de, para, envio, texto)
  select p_competencia, i.matricula, 'feriado', i.de, i.para, v_num, i.texto from jsonb_to_recordset(v_itens) i(origem text, matricula text, de text, para text, texto text) where i.origem = 'feriado';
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

-- ───────────── 6) A foto do mês ─────────────
-- A de antes, com o feriado.
create or replace function fechamento_folha.retrato(p_competencia text)
returns jsonb
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with ap as materialized (select * from fechamento_folha.apuracao(p_competencia))
  select jsonb_build_object(
    'presenca',  (select coalesce(jsonb_agg(to_jsonb(a) order by a.matricula, a.unidade, a.data), '[]') from ap a where a.codigo <> 'P' or a.origem is not null),
    'pontos',    (select coalesce(jsonb_agg(to_jsonb(a) order by a.matricula, a.unidade), '[]') from (select x.matricula, x.unidade, sum(x.pontos) as pontos from ap x group by x.matricula, x.unidade) a),
    'gorjeta',   (select coalesce(jsonb_agg(to_jsonb(g) order by g.matricula, g.unidade), '[]') from fechamento_folha.gorjeta_pessoa(p_competencia) g),
    'premio',    (select coalesce(jsonb_agg(to_jsonb(p) order by p.matricula, p.unidade), '[]') from fechamento_folha.premio_pessoa(p_competencia) p),
    'variavel',  (select coalesce(jsonb_agg(to_jsonb(v) order by v.matricula, v.unidade), '[]') from fechamento_folha.variavel_pessoa(p_competencia) v),
    'feriado',   (select coalesce(jsonb_agg(to_jsonb(f) order by f.matricula, f.unidade), '[]') from fechamento_folha.feriado_pessoa(p_competencia) f),
    'pagamento', (select coalesce(jsonb_agg(to_jsonb(p) order by p.matricula), '[]') from fechamento_folha.pagamento_pessoa(p_competencia) p),
    'itens',     (select coalesce(jsonb_agg(i.item order by i.matricula, i.item ->> 'origem', i.item ->> 'id', i.envio), '[]') from fechamento_folha.itens_mes(p_competencia, true) i));
$$;

-- A de antes, com as horas e o valor do feriado em resultado_mes. Depois disso, mudar a página de Feriados não mexe no mês.
create or replace function fechamento_folha.gravar_foto(p_competencia text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v jsonb; v_depois jsonb; v_pontos jsonb; v_quem text; v_coluna text;
begin
  select fechamento_folha.retrato(p_competencia),
         (select coalesce(jsonb_object_agg(e.matricula || '|' || e.unidade, e.pontos), '{}')
            from (select distinct on (x.matricula, x.unidade) x.* from fechamento_folha.equipe_gorjeta(p_competencia) x order by x.matricula, x.unidade, x.inicio desc) e)
    into v, v_pontos;

  select string_agg(distinct x.nome, ', ') into v_quem
    from jsonb_to_recordset((v -> 'variavel') || (v -> 'pagamento')) x(nome text, cargo text, departamento text, admissao date, demissao date)
   where coalesce(btrim(x.cargo), '') = '' or coalesce(btrim(x.departamento), '') = '' or x.admissao is null or x.demissao < x.admissao;
  if v_quem is not null then raise exception 'Acerte no cadastro o cargo, o departamento ou as datas de: %.', v_quem; end if;

  insert into fechamento_folha.presenca_dia as q (data, matricula, unidade, codigo, pontos, origem, motivo)
  select x.data, x.matricula, x.unidade, x.codigo, x.pontos, coalesce(x.origem, 'cadastro'), x.motivo
    from jsonb_to_recordset(v -> 'presenca') x(data date, matricula text, unidade text, codigo text, pontos numeric, origem text, motivo text)
  on conflict (data, matricula, unidade) do update set codigo = excluded.codigo, pontos = excluded.pontos, origem = excluded.origem, motivo = excluded.motivo;

  insert into fechamento_folha.resultado_mes (competencia, matricula, unidade, nome, departamento, cargo, ponto_gorjeta, gorjeta, admissao, demissao, origem, ponto_premio, dias, dias_periodo, premio, banco_horas, bonificacao, feriado, feriado_minutos)
  select p_competencia, x.matricula, x.unidade, x.nome, x.departamento, x.cargo, coalesce((v_pontos ->> (x.matricula || '|' || x.unidade))::numeric, 0), x.gorjeta, x.admissao, x.demissao, 'calculado',
         x.pontos, x.dias, x.dias_periodo, x.premio, x.banco_horas, x.bonificacao, f.valor, f.minutos
    from jsonb_to_recordset(v -> 'variavel') x(matricula text, unidade text, nome text, departamento text, cargo text, gorjeta numeric, admissao date, demissao date, pontos numeric, dias integer, dias_periodo integer,
                                               premio numeric, banco_horas numeric, bonificacao numeric)
    left join jsonb_to_recordset(v -> 'feriado') f(matricula text, unidade text, minutos integer, valor numeric) on f.matricula = x.matricula and f.unidade = x.unidade;

  insert into fechamento_folha.premio_mes (competencia, matricula, unidade, cheio, descontos, bonus, zerado_por, metas)
  select p_competencia, x.matricula, x.unidade, x.cheio, x.descontos, x.bonus, x.zerado_por, x.metas from jsonb_populate_recordset(null::fechamento_folha.premio_mes, v -> 'premio') x;

  insert into fechamento_folha.pagamento_mes (competencia, matricula, nome, unidade, departamento, cargo, admissao, demissao, dias, dias_periodo, salario, fixo, gorjeta, premio, extras, descontos, adiantamentos, total, partes)
  select p_competencia, x.matricula, x.nome, x.unidade, x.departamento, x.cargo, x.admissao, x.demissao, x.dias, x.dias_periodo, x.salario, x.fixo, x.gorjeta, x.premio, x.extras, x.descontos, x.adiantamentos, x.total, x.partes
    from jsonb_populate_recordset(null::fechamento_folha.pagamento_mes, v -> 'pagamento') x;

  v_depois := fechamento_folha.retrato(p_competencia);
  if v_depois is distinct from v then
    with antes as (select k.key, i from jsonb_each(v) k cross join lateral jsonb_array_elements(k.value) i),
         depois as (select k.key, i from jsonb_each(v_depois) k cross join lateral jsonb_array_elements(k.value) i)
    select string_agg(distinct coalesce(btrim(p.nome), x.i ->> 'matricula'), ', ') into v_quem
      from ((select * from antes except select * from depois) union (select * from depois except select * from antes)) x
      left join tata_plus.profiles p on p.matricula = x.i ->> 'matricula';
    raise exception 'A foto do mês não ficou igual à tela. Nada foi gravado.%', coalesce(' Confira o cadastro de: ' || v_quem || '.', '');
  end if;
  return v;
exception when integrity_constraint_violation then   -- a regra de uma das tabelas da foto recusou
  get stacked diagnostics v_quem = constraint_name, v_coluna = column_name;
  raise exception 'Não deu para guardar a foto do mês (%). Nada foi gravado: avise quem cuida do banco de dados.', coalesce(nullif(v_quem, ''), v_coluna);
end $$;

-- ───────────── 7) A tela do Fechamento ─────────────
-- A de antes. Cada pessoa traz o feriado que está dentro dos extras. As pendências mostram o feriado sem decisão e o que está como Pagamento e não entra na folha.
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
    banco as materialized (select * from fechamento_folha.banco_horas_mes(c.competencia) where not c.fechada),
    feriado as materialized (select d.* from fechamento_folha.feriado_dias(c.competencia) d where d.situacao <> 'entra' and (v_todas or d.matricula = any(v_sub)))
    select jsonb_build_object(
      'competencia', c.competencia, 've_valores', v_valor,
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'enviar',   not c.fechada and v_todas and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::exportar-csv'), false),
      'conferir', not c.fechada and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::conferir-fechamento'), false),
      'concluir', not c.fechada and v_todas and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::concluir-etapa'), false),
      'fechar',   not c.fechada and v_todas and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::fechar-mes'), false),
      'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
                  from fechamento_folha.competencias k where k.competencia >= '2027-01'),
      'etapas', (select jsonb_agg(to_jsonb(s) order by array_position(array['gorjeta', 'premiacao', 'lancamentos'], s.etapa)) from fechamento_folha.situacao_etapas(c.competencia) s),
      'tipos', (select jsonb_agg(jsonb_build_object('id', t.id, 'nome', t.nome, 'sentido', t.sentido, 'em_horas', t.em_horas) order by t.ordem) from fechamento_folha.lancamento_tipos t where t.ativo),
      'envios', (select coalesce(jsonb_agg(jsonb_build_object('numero', e.numero, 'enviado_em', (e.atualizado_em at time zone 'America/Sao_Paulo')::date) order by e.numero), '[]')
                   from fechamento_folha.envios e where e.competencia = c.competencia),
      'pessoas', (select coalesce(jsonb_agg(to_jsonb(g) || jsonb_build_object('saldo_minutos', greatest(0, b.saldo - b.pagar), 'horas_mes', b.horas_mes, 'valor_hora', b.valor_hora, 'feriado', case when v_valor then f.valor end, 'feriado_minutos', case when v_valor then f.minutos end,
                                                       'conferencia', case when k.total_conferido is null then 'pendente' when k.total_conferido = g.total then 'conferido' else 'mudou' end)
                          || case when v_valor then '{}' else jsonb_build_object('valor_hora', null, 'salario', null, 'fixo', null, 'gorjeta', null, 'premio', null, 'extras', null, 'descontos', null, 'adiantamentos', null, 'total', null,
                           'partes', (select jsonb_agg((x - 'feriados') || '{"gorjeta": null, "premio": null, "valor_ponto": null, "premio_descontos": null, "premio_bonus": null, "premio_acrescimo": null}' order by n) from jsonb_array_elements(g.partes) with ordinality k(x, n))) end
                         order by g.nome, g.matricula), '[]')
                    from gente g
                    left join banco b on b.matricula = g.matricula   -- saldo_minutos: o que ainda dá para lançar
                    left join (select x.matricula, sum(x.minutos) as minutos, sum(x.valor) as valor from fechamento_folha.feriado_pessoa(c.competencia) x group by x.matricula) f on f.matricula = g.matricula
                    left join fechamento_folha.conferencias k on k.competencia = c.competencia and k.matricula = g.matricula),
      -- primeiro o que falta enviar
      'itens', (select coalesce(jsonb_agg(i.item order by coalesce(i.envio, 0), i.item ->> 'aba', i.item ->> 'colaborador', i.matricula, i.item ->> 'origem', (i.item ->> 'id')::bigint), '[]')
                  from fechamento_folha.itens_mes(c.competencia, v_valor) i where v_todas or i.matricula = any(v_sub)),
      'historico', (select coalesce(jsonb_agg(jsonb_build_object('competencia', h.competencia, 'unidade', h.unidade, 'departamento', h.departamento, 'total', case when v_valor then h.total end) order by h.competencia, h.unidade, h.departamento), '[]')
                      from (select c.competencia, g.unidade, g.departamento, sum(g.total) as total from gente g group by g.unidade, g.departamento
                            union all
                            select k.competencia, p.unidade, p.departamento, sum(p.total) from fechamento_folha.competencias k cross join lateral fechamento_folha.pagamento_pessoa(k.competencia) p
                             where k.competencia >= '2027-01' and k.competencia <> c.competencia and (v_todas or p.matricula = any(v_sub)) group by k.competencia, p.unidade, p.departamento) h),
      'pendencias', (select coalesce(jsonb_agg(jsonb_build_object('tipo', q.tipo, 'unidade', q.unidade, 'nome', q.nome, 'texto', q.texto) order by q.tipo, q.data, q.nome, q.unidade), '[]')
                       from (select x.tipo, g.unidade, g.nome, x.texto, null::date as data from gente g join banco b on b.matricula = g.matricula
                       cross join lateral (values
                         (coalesce(g.salario, 0) = 0, 'Sem salário', 'O cargo ' || coalesce(g.cargo, '(vazio)') || ', em ' || coalesce(g.departamento, '(vazio)') || ', está sem salário em Cargos e Salários. Até lá, o fixo sai zero e não dá para pagar banco de horas.'),
                         (b.pagar > b.saldo, 'Banco de horas', case when b.demissao is null then 'Tem ' || fechamento_folha.horas(b.pagar) || ' a pagar, e o saldo caiu para ' || fechamento_folha.horas(b.saldo) || '. Mude em Prêmio + Gorjeta antes de gerar o arquivo.'
                            else 'Saiu em ' || to_char(b.demissao, 'DD/MM/YYYY') || ' e tem ' || fechamento_folha.horas(b.pagar) || ' a pagar. O saldo é pago na rescisão: exclua o lançamento.' end)) x(vale, tipo, texto)
                      where x.vale
                      union all
                      select 'Feriado sem decisão', d.unidade, to_char(d.data, 'DD/MM') || coalesce(' · ' || min(d.feriado), ''),   -- uma linha por feriado e unidade: os nomes estão na página Feriados
                             d.unidade || ': ' || count(*) || case when count(*) = 1 then ' pessoa trabalhou' else ' pessoas trabalharam' end || ' e falta escolher pagamento ou folga na página Feriados. O que não for decidido até o mês fechar fica para o seguinte.', d.data
                        from feriado d where d.situacao = 'sem decisão' group by d.unidade, d.data
                      union all
                      select 'Feriado fora da folha', min(d.unidade), d.nome, 'O feriado de ' || string_agg(to_char(d.data, 'DD/MM'), ' e ' order by d.data) || ' está como Pagamento e não entra: '
                               || case d.situacao when 'estagiário' then 'estagiário não recebe feriado na folha. Mude' else 'a pessoa está em Direitos sem horas de contrato (PJ). Acerte o contrato lá ou mude' end || ' a decisão na página Feriados.', null
                        from feriado d where d.situacao in ('sem horas de contrato', 'estagiário') group by d.matricula, d.nome, d.situacao) q)));
end $$;

revoke all on function fechamento_folha.feriado_recebe(text, text, date), fechamento_folha.feriado_dias(text), fechamento_folha.feriado_pessoa(text), fechamento_folha.feriado_sem_baixa(text, text) from public, anon, authenticated;

-- O histórico tem de continuar igual, e o acesso, como era: a página só chega às funções dela.
do $$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if md5((tata_plus.folha_premio_gorjeta('2026-12', 99) - 'banco_horas')::text) is distinct from current_setting('folha.antes') then raise exception 'O histórico da Prêmio + Gorjeta mudou. Nada foi aplicado.'; end if;
  if tata_plus.folha_fechamento('2027-01') -> 'tipos' @> '[{"id": "feriado"}]' then raise exception 'O lançamento manual de feriado continua na lista. Nada foi aplicado.'; end if;
  perform set_config('request.jwt.claims', '', true), set_config('folha.antes', '', false);
  select string_agg(x.oid::regprocedure::text, ', ') into v from pg_proc x
   where (x.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', x.oid, 'execute') or has_function_privilege('authenticated', x.oid, 'execute')))
      or (x.oid in ('tata_plus.folha_premio_gorjeta(text,integer)'::regprocedure, 'tata_plus.folha_fechamento(text)'::regprocedure, 'tata_plus.folha_envio_gerar(text)'::regprocedure)
          and (has_function_privilege('anon', x.oid, 'execute') or not has_function_privilege('authenticated', x.oid, 'execute')));
  if v is not null then raise exception 'Acesso errado em: %. Nada foi aplicado.', v; end if;
end $$;
