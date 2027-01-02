-- Folha de Pagamento, Gorjeta: antes de janeiro/2024, a gorjeta que a folha pagou e a planilha não traz entra mesmo sem o ponto. Pedido do usuário (02/01/2027).
-- Três linhas que já existem com gorjeta zero recebem o valor, uma vez, e travam de novo. As outras entram em linha nova. Nenhum ponto é inventado: sem ele, o ponto fica zero aqui e vazio na aba.
-- A aba Gorjeta passa a mostrar quem tem gorjeta sem ponto. De janeiro/2024 em diante, nada muda. Este arquivo só abre o lugar: os valores entram direto no banco.

-- Para se alguém mudou no banco o que este arquivo troca. Depois, guarda as linhas e o que as abas recebem hoje.
do $antes$
declare v_mudou text;
begin
  select string_agg(x.nome, ', ') into v_mudou from (values ('fechamento_folha.travar_mes_fechado()', 'c5352bf9d3f87f79031af196d888b846'), ('tata_plus.folha_gorjeta(text)', '893159c816b6798845c1100b41b93435'), ('fechamento_folha.gorjeta_pessoa(text)', 'bee163d73fed3980ac9117f64d556bc2')) x(nome, md5) left join pg_proc p on p.oid = to_regprocedure(x.nome) where md5(p.prosrc) is distinct from x.md5;
  select concat_ws(', ', v_mudou, string_agg(x.nome, ', ')) into v_mudou from (values ('resultado_mes_gorjeta', 'c3b595f0974177ec30ffbaba9b6f2ccd'), ('resultado_mes_antes_da_folha', '67f03a1deba6e5dcf429709e0e102629')) x(nome, md5) left join pg_constraint c on c.conrelid = 'fechamento_folha.resultado_mes'::regclass and c.conname = x.nome where md5(pg_get_constraintdef(c.oid)) is distinct from x.md5;
  if v_mudou <> '' then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_mudou; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), ''), true);
  perform set_config('folha.telas_antes', case when nullif(current_setting('request.jwt.claims', true), '') is null then '' else (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia < '2024-01' or x.competencia in ('2024-01', '2025-06', '2026-12') union select '2027-01' where exists (select 1 from fechamento_folha.competencias c where c.competencia = '2027-01')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia in ('2020-05', '2022-03', '2022-07', '2026-12') and x.premio > 0) k)))) end, true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('folha.linhas_antes', (select count(*) || md5(coalesce(sum(hashtext(r::text)::bigint), 0)::text) from fechamento_folha.resultado_mes r), true);
end $antes$;

alter table fechamento_folha.resultado_mes
  drop constraint resultado_mes_gorjeta,
  drop constraint resultado_mes_antes_da_folha,
  -- gorjeta sem ponto só antes de janeiro/2024: a folha mostra o valor, e a planilha não traz a pessoa
  add constraint resultado_mes_gorjeta check (gorjeta = 0 or ((ponto_gorjeta > 0 or competencia < '2024-01') and unidade in ('Itaim', 'Pinheiros'))),
  -- a de antes, com a gorjeta sem ponto: quem não tem gorjeta nem prêmio continua entrando com ponto e valor do prêmio zero
  add constraint resultado_mes_antes_da_folha check (competencia >= '2024-01' or (origem = 'importado' and num_nonnulls(ponto_premio, premio) in (0, 2) and num_nonnulls(dias, dias_periodo, bonificacao, feriado_minutos) = 0 and (ponto_gorjeta > 0 or gorjeta > 0 or premio is not null)));

-- A de antes, com as três linhas de agora no lugar das seis que já entraram.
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
  -- antes de janeiro/2024, a linha de resultado_mes recebe o que ainda está vazio (o prêmio com o ponto, o banco de horas, o feriado e o % do mês), cada campo uma vez, sem mudar mais nada. Depois trava de novo.
  -- A gorjeta zerada só se completa, com o ponto se houver, nas três linhas autorizadas em 02/01/2027: são as únicas zeradas do mês e do departamento abaixo
  if tg_op = 'UPDATE' and tg_table_name = 'resultado_mes' and old.competencia < '2024-01' then
    if (select bool_and(((n.key in ('ponto_premio', 'premio', 'banco_horas', 'feriado', 'mes_pct') and o.valor = 'null')
                         or (n.key in ('ponto_gorjeta', 'gorjeta') and new.gorjeta > 0 and old.gorjeta = 0 and old.ponto_gorjeta = 0 and old.premio > 0 and old.unidade = 'Itaim'
                             and (old.competencia, old.departamento) in (('2020-05', 'Delivery'), ('2022-03', 'Limpeza'), ('2022-07', 'Delivery')))) is true)
          from jsonb_each(to_jsonb(new) - array['atualizado_em', 'atualizado_por']) n cross join lateral (select to_jsonb(old) -> n.key as valor) o where n.value <> o.valor) then
      return new;
    end if;
  end if;
  if tg_op <> 'INSERT' and not (fechamento_folha.competencia_aberta(old.competencia) or (tg_table_name = 'faturamento_mes' and old.competencia < '2024-01')) then
    raise exception 'O mês % está fechado e não pode ser alterado.', old.competencia;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  if not (fechamento_folha.competencia_aberta(new.competencia)
          or (new.competencia < '2024-01' and (tg_table_name = 'faturamento_mes' or (tg_table_name = 'resultado_mes' and tg_op = 'INSERT')))) then
    raise exception 'O mês % está fechado ou não existe.', new.competencia;
  end if;
  return new;
end $$;

-- As duas de antes: quem tem gorjeta sem ponto também aparece.
create or replace function fechamento_folha.gorjeta_pessoa(p_competencia text)
returns table(matricula text, unidade text, gorjeta numeric, provisao numeric)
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
  adiantado as (                                      -- provisão positiva até dezembro/2026: dividida por quem estava na divisão no último dia do período
    select a.matricula, a.unidade, round(l.provisao * l.fica * a.pontos / nullif(sum(a.pontos) over (partition by a.unidade), 0), 6) as valor
      from mes join ap a on a.data = mes.fim join loja l on l.unidade = a.unidade and l.provisao > 0 and p_competencia < '2027-01'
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
   where r.competencia = p_competencia and (r.ponto_gorjeta > 0 or r.gorjeta > 0 or r.ponto_premio is null)
  union all
  select p.matricula, p.unidade, p.valor + case when p.ultima then coalesce(u.total, 0) - sum(p.valor) over (partition by p.unidade) else 0 end, p.provisao
    from pessoa p left join unid u on u.unidade = p.unidade;
$$;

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
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, case when r.gorjeta > 0 then nullif(r.ponto_gorjeta, 0) else r.ponto_gorjeta end as pontos, r.admissao, r.demissao
      from fechamento_folha.resultado_mes r where r.competencia = c.competencia and (r.ponto_gorjeta > 0 or r.gorjeta > 0 or r.ponto_premio is null)   -- quem não tem gorjeta não entra aqui. Antes de janeiro/2024 ela pode vir sem o ponto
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

-- Sem valor novo, as telas e as linhas têm de estar como antes. E as três linhas são só três.
do $depois$
declare v_n integer;
begin
  select count(*) into v_n from fechamento_folha.resultado_mes x where x.gorjeta = 0 and x.ponto_gorjeta = 0 and x.premio > 0 and x.unidade = 'Itaim' and (x.competencia, x.departamento) in (('2020-05', 'Delivery'), ('2022-03', 'Limpeza'), ('2022-07', 'Delivery'));
  if v_n > 3 then raise exception 'A regra abriu % linhas, e não três. Nada foi aplicado.', v_n; end if;
  if (select count(*) || md5(coalesce(sum(hashtext(x::text)::bigint), 0)::text) from fechamento_folha.resultado_mes x) <> current_setting('folha.linhas_antes') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
  if current_setting('folha.telas_antes') <> '' then
    perform set_config('request.jwt.claims', (select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), true);
    if (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia < '2024-01' or x.competencia in ('2024-01', '2025-06', '2026-12') union select '2027-01' where exists (select 1 from fechamento_folha.competencias c where c.competencia = '2027-01')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia in ('2020-05', '2022-03', '2022-07', '2026-12') and x.premio > 0) k)))) <> current_setting('folha.telas_antes') then raise exception 'Alguma tela mudou sem valor novo. Nada foi aplicado.'; end if;
    perform set_config('request.jwt.claims', '', true);
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated']) r where has_function_privilege(r, 'fechamento_folha.gorjeta_pessoa(text)', 'execute')) or has_function_privilege('anon', 'tata_plus.folha_gorjeta(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_gorjeta(text)', 'execute') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
