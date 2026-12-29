-- Folha de Pagamento › o desconto da provisão sai de cada dia.
-- Regra do usuário (29/12/2026): o que foi adiantado é abatido em partes iguais dos dias contabilizados, antes da retenção. É a conta da
-- planilha de dezembro/2026. O adiantamento (provisão positiva) não muda: fica fora dos dias, dividido pelos pontos do último dia.
-- Nenhum dado de pessoa e nenhum valor neste arquivo: tudo é lido no banco. O valor lançado em gorjeta_dia continua o original.

-- Guarda a leitura de todos os meses para comparar no fim.
do $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select c.competencia, tata_plus.folha_gorjeta(c.competencia) as lido from fechamento_folha.competencias c;
  perform set_config('request.jwt.claims', '', true);
end $$;

comment on column fechamento_folha.faturamento_mes.provisao is
  'Adiantamento de gorjeta (positivo) ou desconto do que foi adiantado (negativo), antes da retenção. O adiantamento não faz parte de nenhum dia: é dividido pelos pontos de quem estava na divisão no último dia do período. O desconto sai em partes iguais de cada dia contabilizado.';

-- Quanto sai de cada dia, por unidade. Dias contabilizados = os que têm valor lançado. Enquanto o mês não está todo lançado, contam também
-- os que faltam depois do último lançado (menos as segundas de Pinheiros, que costuma fechar), para o desconto não cair todo nos primeiros.
create or replace function fechamento_folha.desconto_dia(p_competencia text)
returns table (unidade text, valor numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select f.unidade, -f.provisao / (l.dias + n.dias)
    from fechamento_folha.competencias c
    join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.provisao < 0
    cross join lateral (select max(g.data) as ultimo, count(*) as dias
                          from fechamento_folha.gorjeta_dia g where g.unidade = f.unidade and g.data between c.inicio and c.fim) l
    cross join lateral (select count(*) as dias from generate_series(l.ultimo + 1, c.fim, interval '1 day') d
                         where not (f.unidade = 'Pinheiros' and extract(isodow from d::date) = 1)) n
   where c.competencia = p_competencia and l.dias > 0;
$$;
revoke all on function fechamento_folha.desconto_dia(text) from public, anon, authenticated;

-- Leitura da página: o valor do dia já sai com o desconto, e a provisão só vem quando é adiantamento.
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
  provisao as (                                       -- adiantamento: dividido por quem estava na divisão no último dia do período, como na planilha
    select a.matricula, a.unidade, round(f.provisao * (1 - f.retencao_pct / 100) * a.pontos / nullif(sum(a.pontos) over (partition by a.unidade), 0), 6) as valor
      from ap a
      join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = a.unidade and f.provisao > 0
     where a.data = c.fim
  ),
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_gorjeta as pontos, r.gorjeta, r.admissao, r.demissao
      from fechamento_folha.resultado_mes r where r.competencia = c.competencia
    union all
    (select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.pontos, null, e.admissao, e.demissao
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
                          'provisao', case when v_valor and f.provisao > 0 then f.provisao end,
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end)), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- Conferência: qualquer diferença desfaz tudo.
do $$
declare v_erro text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_depois as select a.competencia, a.lido as antes, tata_plus.folha_gorjeta(a.competencia) as lido from folha_antes a;

  -- só mudam o valor do dia e a provisão; em mês sem desconto, nada muda
  select string_agg(m.competencia || ' ' || x.campo, ', ') into v_erro
    from folha_depois m
    cross join lateral jsonb_object_keys(m.antes) x(campo)
    cross join lateral (select case when exists (select 1 from fechamento_folha.faturamento_mes f where f.competencia = m.competencia and f.provisao < 0)
                                    then case x.campo when 'dias' then array['desconto', 'valor'] when 'unidades' then array['desconto', 'provisao']
                                                      when 'pessoas' then array['provisao'] else '{}' end
                                    else array['desconto'] end as fora) k
   where case when jsonb_typeof(m.antes -> x.campo) = 'array'
              then (select jsonb_agg(e - k.fora order by e - k.fora) from jsonb_array_elements(m.antes -> x.campo) e)
                   is distinct from (select jsonb_agg(e - k.fora order by e - k.fora) from jsonb_array_elements(m.lido -> x.campo) e)
              else m.antes -> x.campo is distinct from m.lido -> x.campo end;
  if v_erro is not null then raise exception 'Mudou o que não devia: %', v_erro; end if;

  -- cada dia = lançado − cota; mês todo lançado: a soma dos dias = lançado + provisão (negativa); a provisão não pode aparecer de novo
  select string_agg(f.competencia || ' ' || f.unidade, ', ') into v_erro
    from fechamento_folha.faturamento_mes f
    join fechamento_folha.competencias c on c.competencia = f.competencia
    join folha_depois m on m.competencia = f.competencia
    cross join lateral (select sum((e ->> 'valor')::numeric) as liquido, sum(g.valor) as lancado, count(distinct e ->> 'desconto') as cotas, max(g.data) as ultimo,
                               bool_and((e ->> 'valor')::numeric = g.valor - coalesce((e ->> 'desconto')::numeric, 0)) as certo
                          from jsonb_array_elements(m.lido -> 'dias') e
                          join fechamento_folha.gorjeta_dia g on g.unidade = f.unidade and g.data = (e ->> 'data')::date
                         where e ->> 'unidade' = f.unidade) d
   where f.provisao < 0 and d.lancado is not null
     and (not d.certo or d.cotas <> 1 or (d.ultimo = c.fim and abs(d.liquido - d.lancado - f.provisao) > 0.000001)
          or exists (select 1 from jsonb_array_elements(m.lido -> 'unidades') u where u ->> 'unidade' = f.unidade and u ->> 'provisao' is not null)
          or exists (select 1 from jsonb_array_elements(m.lido -> 'pessoas') p where p ->> 'unidade' = f.unidade and p ->> 'provisao' is not null));
  if v_erro is not null then raise exception 'O desconto não fechou: %', v_erro; end if;

  if has_function_privilege('anon', 'tata_plus.folha_gorjeta(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_gorjeta(text)', 'execute')
     or has_function_privilege('authenticated', 'fechamento_folha.desconto_dia(text)', 'execute') then
    raise exception 'Acesso errado nas funções.';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes, folha_depois;
