-- Folha de Pagamento, Gorjeta: a aba passa a receber também os meses de abril/2018 a dezembro/2023, com o que foi pago a cada pessoa e os encargos da planilha da época.
-- É histórico: cada valor sai como foi gravado em resultado_mes e em gorjeta_encargos_historico, sem dias e sem presença. O banco só soma os totais da unidade. A lista desses meses vem à parte, em meses_anteriores. De janeiro/2024 em diante nada muda.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que a aba recebe hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_gorjeta(text)')) is distinct from '897946b9802e721d592e829fd72f669d' then raise exception 'folha_gorjeta mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.gorjeta', (select md5(string_agg((tata_plus.folha_gorjeta(k.competencia) - 'meses_anteriores')::text, '|' order by k.competencia) || (tata_plus.folha_gorjeta() - 'meses_anteriores')::text) from fechamento_folha.competencias k where k.competencia >= '2024-01'), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- A de antes, aceitando os meses antigos com gorjeta gravada: a lista deles, os encargos de cada pessoa e os totais da unidade.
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
  v_totais  jsonb;                                    -- só nos meses antigos, e só para quem vê valores
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k
   where k.competencia = coalesce(p_competencia, (select fechamento_folha.mes_do_dia(max(g.data)) from fechamento_folha.gorjeta_dia g),
                                  (select max(m.competencia) from fechamento_folha.competencias m))
     and (k.competencia >= '2024-01' or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia));   -- antes de janeiro/2024, só mês com gorjeta gravada
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_calc := not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia);

  with ap as materialized (select * from fechamento_folha.apuracao(c.competencia)),
  desconto as (select * from fechamento_folha.desconto_dia(c.competencia)),   -- a diferença do mês: a parte de cada dia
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
                                                       'admissao', q.admissao, 'demissao', q.demissao)
                                            -- nos meses antigos, os encargos como estão na planilha da época; nulo quando ela não trouxe
                                            || case when c.competencia < '2024-01' then jsonb_build_object('encargos', case when v_valor and h.matricula is not null then
                                                 jsonb_build_object('decimo_terceiro', h.decimo_terceiro, 'ferias', h.ferias, 'fgts', h.fgts, 'inss', h.inss, 'contribuicao_sindical', h.contribuicao_sindical, 'total', h.total) end) else '{}' end
                                            order by q.departamento, q.nome, q.matricula, q.unidade), '[]')
            from gente q left join fechamento_folha.gorjeta_pessoa(c.competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
            left join fechamento_folha.gorjeta_encargos_historico h on h.competencia = c.competencia and h.matricula = q.matricula and h.unidade = q.unidade
           where v_todas or q.matricula = any(v_sub))
    into v_dias, v_exc, v_pessoas;
  if v_calc then
    select coalesce(jsonb_agg(to_jsonb(q) order by q.tipo, q.nome), '[]') into v_pend
      from fechamento_folha.pendencias_gorjeta(c.competencia, case when v_todas then null else coalesce(v_sub, '{}') end) q;
  end if;

  if c.competencia < '2024-01' and v_valor then       -- a soma das pessoas da lista, por unidade. Campo sem nenhum valor no mês fica nulo
    select coalesce(jsonb_agg(to_jsonb(s) order by s.unidade), '[]') into v_totais
      from (select p ->> 'unidade' as unidade, sum((p ->> 'pontos')::numeric) as pontos, sum((p ->> 'gorjeta')::numeric) as gorjeta,
                   sum((p #>> '{encargos,decimo_terceiro}')::numeric) as decimo_terceiro, sum((p #>> '{encargos,ferias}')::numeric) as ferias, sum((p #>> '{encargos,fgts}')::numeric) as fgts,
                   sum((p #>> '{encargos,inss}')::numeric) as inss, sum((p #>> '{encargos,contribuicao_sindical}')::numeric) as contribuicao_sindical, sum((p #>> '{encargos,total}')::numeric) as total
              from jsonb_array_elements(v_pessoas) p group by 1) s;
  end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'calculado', v_calc or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia and r.origem = 'calculado'),
    'editar_presenca', coalesce(v_calc and fechamento_folha.gorjeta_lancavel(c.competencia) and tata_plus.pode_botao('governanca-kpis-rh-folha::editar-presenca'), false),
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss) order by k.competencia)
                from fechamento_folha.competencias k   -- FGTS e INSS em %, os que valiam no fim do período: a mesma regra da folha_premio_gorjeta
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true where k.competencia >= '2024-01'),
    -- os meses de antes, à parte: o que foi pago a cada pessoa e os encargos da planilha, sem dias nem presença
    'meses_anteriores', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fgts', e.fgts, 'inss', e.inss) order by k.competencia), '[]')
                           from fechamento_folha.competencias k
                           left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true
                          where k.competencia < '2024-01' and exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia)),
    -- dias que a página pode lançar ou corrigir
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim,
                            'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'servico', case when v_valor then f.servico end, 'diferenca', case when v_valor then f.provisao end, 'motivo', case when v_valor then f.provisao_motivo end) order by f.unidade), '[]')
                                           from fechamento_folha.faturamento_mes f where f.competencia = k.competencia and f.unidade in ('Itaim', 'Pinheiros'))) order by k.competencia), '[]')
                    from fechamento_folha.competencias k where fechamento_folha.gorjeta_lancavel(k.competencia)),
    'lancados', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end) order by g.data), '[]')
                   from fechamento_folha.gorjeta_dia g join fechamento_folha.competencias k on g.data between k.inicio and k.fim
                  where fechamento_folha.gorjeta_lancavel(k.competencia)),
    -- até fevereiro/2025 o valor do dia já inclui o repique
    'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'retencao', f.retencao_pct,
                          'repique', case when v_valor then case when c.competencia > '2025-02' then coalesce(f.repique, 0) else 0 end end,
                          'provisao', case when v_valor and f.provisao > 0 and c.competencia < '2027-01' then f.provisao end,
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end,
                          'servico', case when v_valor then f.servico end,
                          'lancado', case when v_valor then (select sum(g.valor) from fechamento_folha.gorjeta_dia g where g.unidade = f.unidade and g.data between c.inicio and c.fim) end,
                          'diferenca', case when v_valor then f.provisao end, 'motivo', case when v_valor then f.provisao_motivo end) order by f.unidade), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend)
    || case when c.competencia < '2024-01' then jsonb_build_object('totais', v_totais) else '{}' end;
end $$;

-- De janeiro/2024 em diante, tudo igual. Nos meses antigos, cada pessoa com o valor gravado, e mais nada.
do $depois$
declare v_erro text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if (select md5(string_agg((tata_plus.folha_gorjeta(k.competencia) - 'meses_anteriores')::text, '|' order by k.competencia) || (tata_plus.folha_gorjeta() - 'meses_anteriores')::text) from fechamento_folha.competencias k where k.competencia >= '2024-01') is distinct from current_setting('folha.gorjeta') then raise exception 'A aba mudou de janeiro/2024 em diante. Nada foi aplicado.'; end if;
  select string_agg(x.competencia, ', ' order by x.competencia) into v_erro
    from (select r.competencia, count(*) as n, sum(r.gorjeta) as total, tata_plus.folha_gorjeta(r.competencia) as g from fechamento_folha.resultado_mes r where r.competencia < '2024-01' group by r.competencia) x
   where jsonb_array_length(x.g -> 'pessoas') <> x.n or x.g -> 'dias' <> '[]' or x.g -> 'excecoes' <> '[]' or x.g -> 'pendencias' <> '[]' or (x.g ->> 'editar_presenca')::boolean or (x.g ->> 'calculado')::boolean
      or case when (x.g ->> 've_valores')::boolean then (select sum((p ->> 'gorjeta')::numeric) from jsonb_array_elements(x.g -> 'pessoas') p) <> x.total
                or (select concat_ws('|', count(p ->> 'encargos'), sum((p #>> '{encargos,decimo_terceiro}')::numeric), sum((p #>> '{encargos,ferias}')::numeric), sum((p #>> '{encargos,fgts}')::numeric), sum((p #>> '{encargos,inss}')::numeric), sum((p #>> '{encargos,total}')::numeric)) from jsonb_array_elements(x.g -> 'pessoas') p)
                   <> (select concat_ws('|', count(*), sum(h.decimo_terceiro), sum(h.ferias), sum(h.fgts), sum(h.inss), sum(h.total)) from fechamento_folha.gorjeta_encargos_historico h where h.competencia = x.competencia)
                or x.g -> 'totais' is distinct from (select jsonb_agg(to_jsonb(s) order by s.unidade) from (select r.unidade, sum(r.ponto_gorjeta) as pontos, sum(r.gorjeta) as gorjeta, sum(h.decimo_terceiro) as decimo_terceiro, sum(h.ferias) as ferias, sum(h.fgts) as fgts, sum(h.inss) as inss, sum(h.contribuicao_sindical) as contribuicao_sindical, sum(h.total) as total
                     from fechamento_folha.resultado_mes r left join fechamento_folha.gorjeta_encargos_historico h using (competencia, matricula, unidade) where r.competencia = x.competencia group by r.unidade) s) else false end;
  if v_erro is not null then raise exception 'Mês antigo diferente do gravado: %. Nada foi aplicado.', v_erro; end if;
  if jsonb_array_length(tata_plus.folha_gorjeta() -> 'meses_anteriores') <> (select count(distinct r.competencia) from fechamento_folha.resultado_mes r where r.competencia < '2024-01') then raise exception 'A lista dos meses antigos não saiu certa. Nada foi aplicado.'; end if;
  perform set_config('request.jwt.claims', '', true);
  if has_function_privilege('anon', 'tata_plus.folha_gorjeta(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_gorjeta(text)', 'execute') then raise exception 'Acesso errado na função. Nada foi aplicado.'; end if;
end $depois$;
