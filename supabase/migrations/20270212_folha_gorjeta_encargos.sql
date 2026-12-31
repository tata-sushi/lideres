-- Folha de Pagamento, aba Gorjeta: cada mês passa a trazer o FGTS e o INSS em %, de fechamento_folha.encargos, como a Prêmio + Gorjeta já faz.
-- Até aqui a tela usava dois números escritos nela. O resto do que a função devolve não muda. Sem tabela nova e sem gravar dado.

-- Para se alguém mudou a função no banco. Depois, guarda o que ela devolve hoje, em todos os meses.
do $antes$
begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('tata_plus.folha_gorjeta(text)')) is distinct from 'f376e9a071e6d1a270828d5c64c14c2c' then
    raise exception 'folha_gorjeta não é a versão esperada: nada foi mudado.';
  end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', (select md5(string_agg((tata_plus.folha_gorjeta(k.competencia))::text, '|' order by k.competencia)) from fechamento_folha.competencias k), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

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
       from fechamento_folha.equipe_gorjeta(c.competencia) e where v_calc and e.pontos > 0 order by e.matricula, e.unidade, e.inicio desc)
  )
  select (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor - coalesce(x.valor, 0) end,
                                                       'desconto', case when v_valor then x.valor end, 'pontos', coalesce(s.pontos, 0)) order by g.data, g.unidade), '[]')
            from fechamento_folha.gorjeta_dia g
            left join desconto x on x.unidade = g.unidade
            left join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data
           where g.data between c.inicio and c.fim),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', a.matricula, 'unidade', a.unidade, 'data', a.data, 'codigo', a.codigo,
                                                       'pontos', a.pontos, 'origem', a.origem, 'motivo', a.motivo) order by a.matricula, a.unidade, a.data), '[]')
            from ap a where (a.codigo <> 'P' or a.origem is not null) and (v_todas or a.matricula = any(v_sub))),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', q.matricula, 'nome', q.nome, 'unidade', q.unidade, 'departamento', q.departamento, 'cargo', q.cargo,
                                                       'pontos', q.pontos, 'gorjeta', case when v_valor then p.gorjeta end, 'provisao', case when v_valor then p.provisao end,
                                                       'admissao', q.admissao, 'demissao', q.demissao) order by q.departamento, q.nome, q.matricula, q.unidade), '[]')
            from gente q left join fechamento_folha.gorjeta_pessoa(c.competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
           where v_todas or q.matricula = any(v_sub))
    into v_dias, v_exc, v_pessoas;
  if v_calc then
    select coalesce(jsonb_agg(to_jsonb(q) order by q.tipo, q.nome), '[]') into v_pend
      from fechamento_folha.pendencias_gorjeta(c.competencia, case when v_todas then null else coalesce(v_sub, '{}') end) q;
  end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'calculado', v_calc or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia and r.origem = 'calculado'),
    'editar_presenca', coalesce(v_calc and fechamento_folha.gorjeta_lancavel(c.competencia) and tata_plus.pode_botao('governanca-kpis-rh-folha::editar-presenca'), false),
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss) order by k.competencia)
                from fechamento_folha.competencias k   -- FGTS e INSS em %, os que valiam no fim do período: a mesma regra da folha_premio_gorjeta
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true),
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
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end) order by f.unidade), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- Tirando os dois campos novos, tudo tem de sair igual. E os dois têm de ser os da Prêmio + Gorjeta.
do $depois$
declare f record; v_agora text; v_iguais boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  select md5(string_agg(jsonb_set(g.x, '{meses}', (select jsonb_agg(m - '{fgts,inss}'::text[] order by n) from jsonb_array_elements(g.x -> 'meses') with ordinality y(m, n)))::text, '|' order by g.competencia))
    into v_agora from (select k.competencia, tata_plus.folha_gorjeta(k.competencia) as x from fechamento_folha.competencias k) g;
  if v_agora is distinct from current_setting('folha.antes') then raise exception 'Mudou mais do que o FGTS e o INSS. Nada foi aplicado.'; end if;
  select bool_and(m -> 'fgts' = p -> 'fgts' and m -> 'inss' = p -> 'inss') into v_iguais
    from jsonb_array_elements(tata_plus.folha_gorjeta() -> 'meses') m full join jsonb_array_elements(tata_plus.folha_premio_gorjeta() -> 'meses') p on p ->> 'competencia' = m ->> 'competencia';
  if v_iguais is not true then raise exception 'O FGTS ou o INSS não é o mesmo da Prêmio + Gorjeta. Nada foi aplicado.'; end if;
  perform set_config('request.jwt.claims', '', true);
  select p.prosecdef, p.provolatile, p.proconfig, has_function_privilege('authenticated', p.oid, 'execute') as logado, has_function_privilege('anon', p.oid, 'execute') as sem_login
    into f from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_gorjeta(text)');
  if not (f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=fechamento_folha, tata_plus, public'] and f.logado and not f.sem_login) then
    raise exception 'As permissões de folha_gorjeta não ficaram como antes: nada foi mudado.';
  end if;
end $depois$;
