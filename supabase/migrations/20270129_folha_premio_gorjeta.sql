-- Folha de Pagamento › aba Prêmio + Gorjeta e o total da gorjeta de cada pessoa. Roteiro: git-claude/folha-base-de-dados.md.
-- Nenhum dado de pessoa e nenhum valor pago neste arquivo: tudo é lido no banco.
--
-- 1) encargos                 — FGTS e INSS, com a data em que passam a valer.
-- 2) resultado_mes            — a foto do mês ganha pontos do prêmio, dias, prêmio, banco de horas e bonificação.
-- 3) dias_pessoa()            — quantos dias do período contam para cada pessoa. premio_pessoa() passa a ler daqui.
-- 4) gorjeta_pessoa()         — a única conta da gorjeta do mês por pessoa. folha_gorjeta() devolve esse valor também no mês aberto.
-- 5) copiar_retencao()        — o mês novo já começa com a retenção do anterior.
-- 6) variavel_pessoa() e folha_premio_gorjeta() — gorjeta, prêmio, banco de horas e bonificação de cada pessoa, mês a mês.

-- Para se alguém mudou no banco as funções que este arquivo troca. Depois, guarda o que as abas leem hoje, para comparar no fim.
do $$
declare v_mudou text;
begin
  select string_agg(v.nome, ', ') into v_mudou
    from (values ('fechamento_folha.rotina_diaria', '421c5cf39bf6c7a9773d944e64c638a6'), ('fechamento_folha.premio_pessoa', '63b6afa059298a9e3b21bb6a599affd1'),
                 ('tata_plus.folha_gorjeta', '563b3f5b1973056f889661fca222e8c3'), ('tata_plus.folha_faturamento', '5b8d2711b0262e03d4b977a706ab0444')) v(nome, marca)
   where not exists (select 1 from pg_proc p where p.pronamespace::regnamespace::text || '.' || p.proname = v.nome and md5(p.prosrc) = v.marca);
  if v_mudou is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_mudou; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as select c.competencia, tata_plus.folha_gorjeta(c.competencia) as lido from fechamento_folha.competencias c;
  create temp table outras_antes as select tata_plus.folha_faturamento() as faturamento, tata_plus.folha_premiacao() as premiacao;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────── 1) Encargos ─────────────
create table if not exists fechamento_folha.encargos (
  vigente_desde  date primary key,                    -- vale do período que termina nesta data ou depois, até a linha seguinte
  fgts           numeric not null,                    -- em %, só sobre gorjeta e banco de horas
  inss           numeric not null,
  atualizado_em  timestamptz,
  atualizado_por text,
  constraint encargos_valores check (least(fgts, inss) >= 0 and greatest(fgts, inss) <= 100)
);
insert into fechamento_folha.encargos (vigente_desde, fgts, inss) values ('2024-01-01', 8, 26.8) on conflict do nothing;

-- Mês fechado mostra sempre o mesmo: não aceita encargo que valeria para ele.
create or replace function fechamento_folha.travar_encargos()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if exists (select 1 from fechamento_folha.competencias c where c.fechada and c.fim >= least(old.vigente_desde, new.vigente_desde)) then
    raise exception 'Estes encargos valem para mês já fechado. Use uma data depois dele.';
  end if;
  return coalesce(new, old);
end $$;

alter table fechamento_folha.encargos enable row level security;
create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.encargos
  for each row execute function fechamento_folha.travar_encargos();
create or replace trigger travar_truncate before truncate on fechamento_folha.encargos
  for each statement execute function fechamento_folha.travar_mes_fechado();
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.encargos
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.encargos
  for each row execute function registro.registrar_movimentacao('vigente_desde');
create or replace trigger registrar_truncate after truncate on fechamento_folha.encargos
  for each statement execute function registro.registrar_truncate();

-- ───────────── 2) A foto completa ─────────────
-- As seis colunas entram juntas. Só ficam vazias nos meses importados, até a planilha do prêmio chegar.
alter table fechamento_folha.resultado_mes
  add column if not exists ponto_premio numeric,
  add column if not exists dias         integer,      -- dias que contam para a pessoa nesta unidade
  add column if not exists dias_periodo integer,
  add column if not exists premio       numeric(14,2),
  add column if not exists banco_horas  numeric(14,2),
  add column if not exists bonificacao  numeric(14,2);
alter table fechamento_folha.resultado_mes drop constraint if exists resultado_mes_completo;
alter table fechamento_folha.resultado_mes add constraint resultado_mes_completo check (
  num_nonnulls(ponto_premio, dias, dias_periodo, premio, banco_horas, bonificacao) = case when origem = 'importado' and premio is null then 0 else 6 end);
alter table fechamento_folha.resultado_mes drop constraint if exists resultado_mes_premio;
alter table fechamento_folha.resultado_mes add constraint resultado_mes_premio check (least(ponto_premio, premio, dias) >= 0 and dias <= dias_periodo);

-- ───────────── 3) Dias que contam ─────────────
-- Uma linha por pessoa e unidade. Mês aberto: os dias na unidade, menos afastamento pelo INSS, suspensão de contrato e licença-maternidade.
-- Mês gravado: o da foto ou, se ela ainda não tem, os dias que a apuração não marcou como fora da empresa ou em outra unidade.
create or replace function fechamento_folha.dias_pessoa(p_competencia text)
returns table (matricula text, unidade text, dias integer, dias_periodo integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.competencia, c.inicio, c.fim, c.fim - c.inicio + 1 as total, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  )
  select r.matricula, r.unidade, coalesce(r.dias, mes.total - coalesce(f.dias, 0))::integer, mes.total
    from mes
    join fechamento_folha.resultado_mes r on mes.gravado and r.competencia = mes.competencia
    left join (select p.matricula, p.unidade, count(*) as dias from mes join fechamento_folha.presenca_dia p on p.data between mes.inicio and mes.fim
                where p.codigo in ('ADM', 'DEM', 'TRO') group by p.matricula, p.unidade) f on f.matricula = r.matricula and f.unidade = r.unidade
  union all
  select b.matricula, b.unidade, (sum(b.fim - b.inicio + 1) - coalesce(max(f.dias), 0))::integer, max(mes.total)
    from mes
    join fechamento_folha.pessoa_mes b on not mes.gravado and b.competencia = mes.competencia
    left join (select a.matricula, a.unidade, count(*) as dias from mes cross join lateral fechamento_folha.ausencias_mes(mes.competencia) a
                where not mes.gravado and (a.codigo = 'AF' or (a.codigo = 'L' and a.motivo ~* 'maternidade')) group by a.matricula, a.unidade) f on f.matricula = b.matricula and f.unidade = b.unidade
   group by b.matricula, b.unidade;
$$;

-- A mesma conta de antes: só os dias passam a vir de dias_pessoa().
create or replace function fechamento_folha.premio_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, pontos numeric, admissao date, demissao date, dias integer, dias_periodo integer,
               cheio numeric, descontos numeric, bonus numeric, premio numeric, zerado_por text, falta_apurar boolean, metas jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, a.inicio as antes_inicio, a.fim as antes_fim
      from fechamento_folha.competencias c
      left join fechamento_folha.competencias a on a.fim = c.inicio - 1
     where c.competencia = p_competencia
  ),
  aus as materialized (select * from fechamento_folha.ausencias_mes(p_competencia)),
  conta as (                                          -- contam no mês inteiro, mesmo com troca de unidade
    select a.matricula, count(*) filter (where a.codigo = 'F') as faltas, count(*) filter (where a.codigo = 'S') as suspensoes, count(*) filter (where a.codigo = 'A') as atestados
      from aus a group by a.matricula
  ),
  antes as (                                          -- atestados do período anterior: do absenteísmo, para não mudarem quando aquele mês for gravado
    select x.matricula, count(*) as atestados
      from mes join dp_rh.ausencias x on x.data_falta between mes.antes_inicio and mes.antes_fim and not coalesce(x.excluido, false)
     where coalesce(fechamento_folha.codigo_ausencia(x.devolutiva), fechamento_folha.codigo_ausencia(x.tipo)) = 'A'
     group by x.matricula
  ),
  base as (
    select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.ponto_premio as pontos, e.admissao, e.demissao,
           d.dias, d.dias_periodo,
           round(e.ponto_premio * coalesce(r.valor_ponto, 0), 2) as cheio, r.faltas_zera, r.atestados_desconta, r.atestados_zera,
           case when e.demissao between mes.inicio and mes.fim then 'Demissão em ' || to_char(e.demissao, 'DD/MM/YYYY') end as saiu
      from fechamento_folha.equipe_mes(p_competencia) e
      cross join mes
      join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = e.matricula and d.unidade = e.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = e.unidade
     where e.ponto_premio > 0
     order by e.matricula, e.unidade, e.inicio desc
  ),
  apurada as (                                        -- uma linha por pessoa e meta do departamento dela
    select b.matricula, b.unidade, b.pontos, b.cheio, m.id, m.ordem, m.nome, m.tipo, m.valor, x.resultado as manual, a.detalhe, coalesce(x.resultado, a.resultado) as resultado
      from base b
      join fechamento_folha.premio_metas m on m.competencia = p_competencia and m.unidade = b.unidade and m.departamento = b.departamento
      left join conta c on c.matricula = b.matricula
      left join antes q on q.matricula = b.matricula
      left join fechamento_folha.faturamento_mes f on f.competencia = p_competencia and f.unidade = b.unidade
      left join fechamento_folha.faixa_pedidos() p on p.competencia = p_competencia and p.unidade = b.unidade
      left join fechamento_folha.premio_resultados x on x.meta_id = m.id and x.matricula is not distinct from case m.nivel when 'Individual' then b.matricula end
                                                    and coalesce(m.automatica not like 'ped%', true)
      cross join lateral (select coalesce(c.faltas, 0) as faltas, coalesce(c.suspensoes, 0) as suspensoes, coalesce(c.atestados, 0) + coalesce(q.atestados, 0) as atestados) n
      cross join lateral (
        select case m.automatica
                 when 'faltas'    then case when n.faltas >= b.faltas_zera then 'zera' when n.faltas + n.suspensoes > 0 then 'nao' else 'ok' end
                 when 'atestados' then case when n.atestados >= b.atestados_zera then 'zera' when n.atestados >= b.atestados_desconta then 'nao' else 'ok' end
                 when 'ped-min'   then case when f.pedidos > p.minimo then 'ok' when f.pedidos <= p.minimo then 'nao' end
                 when 'ped-meta'  then case when f.pedidos >= p.maximo then 'ok' when f.pedidos < p.maximo then 'nao' end end as resultado,
               case when m.automatica = 'faltas' then n.faltas || case when n.faltas > 1 then ' faltas' else ' falta' end || ' e ' || n.suspensoes || case when n.suspensoes > 1 then ' suspensões' else ' suspensão' end
                    when m.automatica = 'atestados' then n.atestados || case when n.atestados > 1 then ' dias' else ' dia' end || ' de atestado, com o período anterior'
                    when m.automatica like 'ped%' then case when f.pedidos is null then 'Falta lançar os pedidos do mês' when p.minimo is null or p.maximo is null then 'Falta o orçamento ou os percentuais de pedidos'
                                                            else translate(to_char(f.pedidos, 'FM999,999,990'), ',', '.') || ' pedidos' end end as detalhe) a
  ),
  meta as (
    select x.*, case when x.tipo = 'bonus' and x.resultado = 'ok' then round(x.pontos * x.valor, 2) when x.tipo = 'desconto' and x.resultado = 'nao' then round(x.cheio * x.valor / 100, 2) else 0 end as conta
      from apurada x
  ),
  total as (
    select m.matricula, m.unidade, sum(m.conta) filter (where m.tipo = 'desconto') as descontos, sum(m.conta) filter (where m.tipo = 'bonus') as bonus,
           string_agg(m.nome, ', ' order by m.ordem) filter (where m.resultado = 'zera') as zerado, bool_or(m.resultado is null) as falta,
           jsonb_agg(jsonb_build_object('meta_id', m.id, 'resultado', m.resultado, 'manual', m.manual, 'detalhe', m.detalhe, 'valor', m.conta) order by m.ordem) as metas
      from meta m group by m.matricula, m.unidade
  )
  select b.matricula, b.nome, b.unidade, b.departamento, b.cargo, b.pontos, b.admissao, b.demissao, b.dias, b.dias_periodo, b.cheio, v.descontos, v.bonus,
         case when v.zerado is null then round(greatest(0, b.cheio - v.descontos + v.bonus) * b.dias / b.dias_periodo, 2) else 0 end,
         v.zerado, v.zerado is null and b.dias > 0 and coalesce(t.falta, false), coalesce(t.metas, '[]')
    from base b
    left join total t on t.matricula = b.matricula and t.unidade = b.unidade
    cross join lateral (select coalesce(t.descontos, 0) as descontos, coalesce(t.bonus, 0) as bonus, coalesce(b.saiu, t.zerado) as zerado) v;
$$;

-- ───────────── 4) Gorjeta do mês por pessoa ─────────────
-- Mês gravado: o que foi pago. Mês aberto: soma dos dias (já com o desconto da provisão) + repique + provisão, arredondada só no fim. A
-- sobra de centavos vai para a última pessoa da unidade, em ordem alfabética: a soma das pessoas é igual ao total da unidade.
create or replace function fechamento_folha.gorjeta_pessoa(p_competencia text)
returns table (matricula text, unidade text, gorjeta numeric, provisao numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  ap as materialized (select a.matricula, a.unidade, a.data, a.pontos from fechamento_folha.apuracao(p_competencia) a),
  loja as (                                           -- fica: a parte que vai para a equipe, depois da retenção
    select f.unidade, 1 - f.retencao_pct / 100 as fica, round(coalesce(f.repique, 0) * (1 - f.retencao_pct / 100), 2) as repique, f.provisao
      from fechamento_folha.faturamento_mes f where f.competencia = p_competencia and f.retencao_pct is not null
  ),
  adiantado as (                                      -- provisão positiva: dividida por quem estava na divisão no último dia do período
    select a.matricula, a.unidade, round(l.provisao * l.fica * a.pontos / nullif(sum(a.pontos) over (partition by a.unidade), 0), 6) as valor
      from mes join ap a on a.data = mes.fim join loja l on l.unidade = a.unidade and l.provisao > 0
  ),
  dia as (                                            -- o que cada dia lançado tem para dividir, e entre quantos pontos
    select g.unidade, g.data, s.pontos, (g.valor - coalesce(x.valor, 0)) * l.fica as liquido
      from mes
      join fechamento_folha.gorjeta_dia g on not mes.gravado and g.data between mes.inicio and mes.fim
      join loja l on l.unidade = g.unidade
      join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data and s.pontos > 0
      left join fechamento_folha.desconto_dia(p_competencia) x on x.unidade = g.unidade
  ),
  unid as (                                           -- total a dividir na unidade; o repique sai pelos pontos do mês
    select l.unidade, l.repique / sum(d.pontos) as repique_ponto,
           round(round(coalesce(sum(d.liquido) + l.repique, 0) + case when exists (select 1 from adiantado v where v.unidade = l.unidade and v.valor > 0) then l.provisao * l.fica else 0 end, 6), 2) as total
      from loja l left join dia d on d.unidade = l.unidade group by l.unidade, l.fica, l.repique, l.provisao
  ),
  conta as (
    select a.matricula, a.unidade, sum(a.pontos * (d.liquido / d.pontos + u.repique_ponto)) as valor
      from ap a join dia d on d.unidade = a.unidade and d.data = a.data join unid u on u.unidade = a.unidade group by a.matricula, a.unidade
  ),
  pessoa as (
    select q.matricula, q.unidade, v.valor as provisao, round(round(coalesce(c.valor, 0) + coalesce(v.valor, 0), 6), 2) as valor,
           row_number() over (partition by q.unidade order by coalesce(c.valor, 0) + coalesce(v.valor, 0) >= 1 desc, btrim(p.nome) desc, q.matricula desc) = 1 as ultima
      from (select distinct a.matricula, a.unidade from mes join ap a on not mes.gravado) q
      join tata_plus.profiles p on p.matricula = q.matricula
      left join conta c on c.matricula = q.matricula and c.unidade = q.unidade
      left join adiantado v on v.matricula = q.matricula and v.unidade = q.unidade
  )
  select r.matricula, r.unidade, r.gorjeta, v.valor
    from fechamento_folha.resultado_mes r
    left join adiantado v on v.matricula = r.matricula and v.unidade = r.unidade
   where r.competencia = p_competencia and (r.ponto_gorjeta > 0 or r.ponto_premio is null)
  union all
  select p.matricula, p.unidade, p.valor + case when p.ultima then coalesce(u.total, 0) - sum(p.valor) over (partition by p.unidade) else 0 end, p.provisao
    from pessoa p left join unid u on u.unidade = p.unidade;
$$;

-- Leitura da aba Gorjeta: igual à de antes, mas pessoas[].gorjeta vem preenchida também no mês aberto.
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
  desconto as (select * from fechamento_folha.desconto_dia(c.competencia)),   -- provisão negativa: sai de cada dia
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_gorjeta as pontos, r.admissao, r.demissao
      from fechamento_folha.resultado_mes r where r.competencia = c.competencia and (r.ponto_gorjeta > 0 or r.ponto_premio is null)   -- quem só tem prêmio não entra aqui
    union all
    (select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.pontos, e.admissao, e.demissao
       from fechamento_folha.equipe_gorjeta(c.competencia) e where v_calc and e.pontos > 0 order by e.matricula, e.unidade, e.inicio)
  )
  select (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor - coalesce(x.valor, 0) end,
                                                       'desconto', case when v_valor then x.valor end, 'pontos', coalesce(s.pontos, 0)) order by g.data, g.unidade), '[]')
            from fechamento_folha.gorjeta_dia g
            left join desconto x on x.unidade = g.unidade
            left join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data
           where g.data between c.inicio and c.fim),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', a.matricula, 'unidade', a.unidade, 'data', a.data, 'codigo', a.codigo,
                                                       'pontos', a.pontos, 'origem', a.origem, 'motivo', a.motivo)), '[]')
            from ap a where (a.codigo <> 'P' or a.origem is not null) and (v_todas or a.matricula = any(v_sub))),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', q.matricula, 'nome', q.nome, 'unidade', q.unidade, 'departamento', q.departamento, 'cargo', q.cargo,
                                                       'pontos', q.pontos, 'gorjeta', case when v_valor then p.gorjeta end, 'provisao', case when v_valor then p.provisao end,
                                                       'admissao', q.admissao, 'demissao', q.demissao)), '[]')
            from gente q left join fechamento_folha.gorjeta_pessoa(c.competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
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
                          'provisao', case when v_valor and f.provisao > 0 then f.provisao end,
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end)), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- ───────────── 5) Retenção do mês novo ─────────────
-- Sem ela a gorjeta não calcula. Só preenche o que está vazio: o que for lançado na página vale mais.
create or replace function fechamento_folha.copiar_retencao(p_competencia text)
returns void
language sql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  insert into fechamento_folha.faturamento_mes as t (competencia, unidade, retencao_pct)
  select distinct on (f.unidade) p_competencia, f.unidade, f.retencao_pct
    from fechamento_folha.faturamento_mes f
   where f.competencia < p_competencia and f.unidade in ('Itaim', 'Pinheiros') and f.retencao_pct is not null
   order by f.unidade, f.competencia desc
  on conflict (competencia, unidade) do update set retencao_pct = excluded.retencao_pct where t.retencao_pct is null;
$$;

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
    if r.competencia >= '2027-01' then
      perform fechamento_folha.criar_regra(r.competencia);
      perform fechamento_folha.copiar_retencao(r.competencia);
    end if;
  end loop;
  return jsonb_build_object('dia', p_hoje, 'lotacoes', v_lotacoes, 'base', v_base);
end $$;

-- Leitura da aba Faturamento: igual à de antes.
create or replace function tata_plus.folha_faturamento()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_valor boolean := tata_plus.pode_ver_valores('folha');
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    've_valores', v_valor,
    'meses', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim, 'fechada', c.fechada) order by c.competencia), '[]'::jsonb)
                from fechamento_folha.competencias c),
    'numeros', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'competencia', x.competencia, 'unidade', x.unidade, 'pedidos', x.pedidos, 'retencao', x.retencao_pct,
               'pct', round(x.serv / nullif(x.salao, 0) * 100, 2),
               'bruto',    case when v_valor then x.bruto end,
               'liquido',  case when v_valor then x.liquido end,
               'salao',    case when v_valor then x.salao end,
               'servico',  case when v_valor then x.serv end,
               'servMes',  case when v_valor then x.servico end,
               'repique',  case when v_valor then x.repique end,
               'servRep',  case when v_valor then x.serv + coalesce(x.repique, 0) end,
               'total',    case when v_valor then round((x.serv + coalesce(x.repique, 0)) * (1 - x.retencao_pct / 100), 2) end)
             order by x.competencia, x.unidade), '[]'::jsonb)
        from (select f.*,
                     -- serviço do mês informado; se não houver, a soma dos dias lançados na Gorjeta
                     coalesce(f.servico, (select sum(g.valor) from fechamento_folha.gorjeta_dia g
                                           where g.unidade = f.unidade and g.data between c.inicio and c.fim)) as serv
                from fechamento_folha.faturamento_mes f
                join fechamento_folha.competencias c using (competencia)
               -- mês em que ninguém lançou nada (só a retenção copiada do anterior) não aparece: a aba abre no último mês com números
               where num_nonnulls(f.bruto, f.liquido, f.salao, f.servico, f.repique, f.pedidos, f.provisao) > 0
                  or f.retencao_pct is distinct from (select a.retencao_pct from fechamento_folha.faturamento_mes a
                                                       where a.unidade = f.unidade and a.competencia < f.competencia and a.retencao_pct is not null order by a.competencia desc limit 1)) x));
end $$;

-- ───────────── 6) Prêmio + Gorjeta ─────────────
-- Uma linha por pessoa e unidade: quem tem pontos de gorjeta ou de prêmio. Mês gravado: a foto, com nulo no que ainda não foi importado.
-- Mês aberto: as mesmas contas das abas Gorjeta e Premiação. Banco de horas e bonificação entram com a aba Lançamentos.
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
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.admissao, r.demissao, r.ponto_premio as pontos, r.gorjeta, r.premio, r.banco_horas, r.bonificacao
      from mes join fechamento_folha.resultado_mes r on mes.gravado and r.competencia = mes.competencia
    union all
    select e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.admissao, e.demissao, e.ponto_premio, coalesce(g.gorjeta, 0), coalesce(p.premio, 0), 0, 0
      from (select distinct on (x.matricula, x.unidade) x.* from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x
             where not mes.gravado and (x.ponto_gorjeta > 0 or x.ponto_premio > 0) order by x.matricula, x.unidade, x.inicio desc) e
      left join (select x.* from mes cross join lateral fechamento_folha.gorjeta_pessoa(mes.competencia) x where not mes.gravado) g on g.matricula = e.matricula and g.unidade = e.unidade
      left join (select x.* from mes cross join lateral fechamento_folha.premio_pessoa(mes.competencia) x where not mes.gravado) p on p.matricula = e.matricula and p.unidade = e.unidade
  )
  select q.matricula, q.nome, q.unidade, q.departamento, q.cargo, q.admissao, q.demissao, q.pontos, d.dias, d.dias_periodo, q.gorjeta, q.premio, q.banco_horas, q.bonificacao,
         q.gorjeta + coalesce(q.premio, 0) + coalesce(q.banco_horas, 0) + coalesce(q.bonificacao, 0)
    from gente q
    left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade;
$$;

-- O mês pedido e os anteriores, até p_meses no total.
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
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))));
end $$;

-- ───────────── 7) Acesso ─────────────
revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;
revoke all on function tata_plus.folha_premio_gorjeta(text, integer) from public, anon;
grant execute on function tata_plus.folha_premio_gorjeta(text, integer) to authenticated;

-- ───────────── 8) Primeira carga e conferência ─────────────
-- Se algo não bater, nada desta migration fica.
do $$
declare v_erro text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);

  -- Gorjeta: nada muda, fora o total da pessoa no mês aberto, que vinha vazio
  create temp table folha_agora as select a.competencia, a.lido as antes, tata_plus.folha_gorjeta(a.competencia) as agora from folha_antes a;
  select string_agg(m.competencia || ' ' || x.campo, ', ') into v_erro
    from folha_agora m
    cross join lateral jsonb_object_keys(m.antes) x(campo)
    cross join lateral (select case when x.campo = 'pessoas' and (m.antes ->> 'calculado')::boolean then array['gorjeta'] else '{}'::text[] end as fora) k
   where case when jsonb_typeof(m.antes -> x.campo) = 'array'
              then (select jsonb_agg(e - k.fora order by e - k.fora) from jsonb_array_elements(m.antes -> x.campo) e)
                   is distinct from (select jsonb_agg(e - k.fora order by e - k.fora) from jsonb_array_elements(m.agora -> x.campo) e)
              else m.antes -> x.campo is distinct from m.agora -> x.campo end;
  if v_erro is not null then raise exception 'A aba Gorjeta mudou: %', v_erro; end if;
  if exists (select 1 from outras_antes a where a.faturamento is distinct from tata_plus.folha_faturamento() or a.premiacao is distinct from tata_plus.folha_premiacao()) then
    raise exception 'A aba Faturamento ou a Premiação mudou.';
  end if;

  -- A retenção dos meses já abertos. No Faturamento não aparece mês novo: só muda a retenção que faltava e o total que depende dela
  for v_erro in select c.competencia from fechamento_folha.competencias c where c.competencia >= '2027-01' and not c.fechada order by c.competencia loop
    perform fechamento_folha.copiar_retencao(v_erro);
  end loop;
  if (select jsonb_agg(e - array['retencao', 'total'] order by n) from outras_antes a cross join lateral jsonb_array_elements(a.faturamento -> 'numeros') with ordinality x(e, n))
     is distinct from (select jsonb_agg(e - array['retencao', 'total'] order by n) from jsonb_array_elements(tata_plus.folha_faturamento() -> 'numeros') with ordinality x(e, n)) then
    raise exception 'A retenção copiada mudou a aba Faturamento.';
  end if;

  -- Prêmio + Gorjeta: o mesmo valor das outras abas em cada pessoa, e uma linha só por pessoa, unidade e mês
  create temp table folha_linhas as
    select l.* from jsonb_to_recordset(tata_plus.folha_premio_gorjeta((select max(c.competencia) from fechamento_folha.competencias c), 1000) -> 'linhas')
                 as l(competencia text, matricula text, unidade text, dias integer, dias_periodo integer, gorjeta numeric, premio numeric, banco_horas numeric, bonificacao numeric, total numeric);
  update folha_agora m set agora = tata_plus.folha_gorjeta(m.competencia) where m.competencia >= '2027-01';   -- agora com a retenção
  create temp table folha_gorjetas as
    select m.competencia, p.* from folha_agora m cross join lateral jsonb_to_recordset(m.agora -> 'pessoas') as p(matricula text, unidade text, gorjeta numeric, provisao numeric);
  select string_agg(distinct coalesce(l.competencia, g.competencia), ', ') into v_erro
    from folha_linhas l full join folha_gorjetas g using (competencia, matricula, unidade) where coalesce(l.gorjeta, 0) <> coalesce(g.gorjeta, 0) or l.matricula is null;
  if v_erro is not null then raise exception 'A gorjeta não é a mesma nas duas abas: %', v_erro; end if;
  select string_agg(distinct p.unidade, ', ') into v_erro
    from (select x.unidade, x.matricula, x.premio, x.dias from fechamento_folha.competencias c cross join lateral fechamento_folha.premio_pessoa(c.competencia) x where c.competencia = '2027-01') p
    left join folha_linhas l on l.competencia = '2027-01' and l.matricula = p.matricula and l.unidade = p.unidade where l.premio is distinct from p.premio or l.dias is distinct from p.dias;
  if v_erro is not null then raise exception 'O prêmio não é o mesmo nas duas abas: %', v_erro; end if;
  if exists (select 1 from folha_linhas l group by l.competencia, l.matricula, l.unidade having count(*) > 1)
     or exists (select 1 from folha_linhas l where l.total is distinct from l.gorjeta + coalesce(l.premio, 0) + coalesce(l.banco_horas, 0) + coalesce(l.bonificacao, 0) or (l.dias between 0 and l.dias_periodo) is not true) then
    raise exception 'Há linha repetida, total que não soma ou dias errados em Prêmio + Gorjeta.';
  end if;

  -- Mês aberto: a soma das pessoas é o total da unidade, ao centavo (dias + repique + provisão, depois da retenção)
  select string_agg(q.competencia || ' ' || q.unidade, ', ') into v_erro
    from (select m.competencia, u ->> 'unidade' as unidade, 1 - (u ->> 'retencao')::numeric / 100 as fica, (u ->> 'repique')::numeric as repique, m.agora
            from folha_agora m cross join lateral jsonb_array_elements(m.agora -> 'unidades') u where (m.agora ->> 'calculado')::boolean and u ->> 'retencao' is not null) q
    cross join lateral (select sum((d ->> 'valor')::numeric) as valor from jsonb_array_elements(q.agora -> 'dias') d where d ->> 'unidade' = q.unidade and (d ->> 'pontos')::numeric > 0) d
    cross join lateral (select coalesce(sum(g.gorjeta), 0) as gorjeta, coalesce(sum(g.provisao), 0) as provisao from folha_gorjetas g where g.competencia = q.competencia and g.unidade = q.unidade) p
   where abs(p.gorjeta - (coalesce(d.valor * q.fica + round(q.repique * q.fica, 2), 0) + p.provisao)) > 0.006;
  if v_erro is not null then raise exception 'A soma das pessoas não é o total da unidade: %', v_erro; end if;

  if has_function_privilege('anon', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute')
     or has_function_privilege('authenticated', 'fechamento_folha.gorjeta_pessoa(text)', 'execute') or has_table_privilege('authenticated', 'fechamento_folha.encargos', 'select') then
    raise exception 'Acesso errado nas funções.';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes, outras_antes, folha_agora, folha_linhas, folha_gorjetas;
